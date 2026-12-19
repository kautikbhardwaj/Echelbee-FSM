<?php
/**
 * Plugin Name: Ech El Bee service request queue
 * Description: Records queued service requests in FSM and sends the support notice.
 */

if (!defined('ABSPATH')) exit;

function echelbee_intake_setting($name, $fallback = '') {
    $value = getenv($name);
    if ($value !== false && trim($value) !== '') return trim($value);
    $constant = 'FSM_' . $name;
    if (defined($constant) && trim((string) constant($constant)) !== '') {
        return trim((string) constant($constant));
    }
    return $fallback;
}

function echelbee_b64url($value) {
    return rtrim(strtr(base64_encode($value), '+/', '-_'), '=');
}

function echelbee_firestore_access_token() {
    $credentialPath = echelbee_intake_setting('FIREBASE_SERVICE_ACCOUNT_PATH');
    if ($credentialPath === '' || !is_readable($credentialPath)) {
        throw new RuntimeException('Firebase server credential is not configured.');
    }
    $resolvedPath = realpath($credentialPath);
    $webRoot = realpath(ABSPATH);
    if (!$resolvedPath || ($webRoot && strpos($resolvedPath, $webRoot . DIRECTORY_SEPARATOR) === 0)) {
        throw new RuntimeException('Firebase credential must be stored outside the public website directory.');
    }
    $credentials = json_decode(file_get_contents($resolvedPath), true);
    if (!is_array($credentials)
        || empty($credentials['client_email'])
        || empty($credentials['private_key'])
        || empty($credentials['project_id'])) {
        throw new RuntimeException('Firebase server credential is invalid.');
    }

    $cacheKey = 'echelbee_firestore_token_' . substr(hash('sha256', $credentials['client_email']), 0, 16);
    $cached = get_transient($cacheKey);
    if (is_array($cached) && !empty($cached['token'])) return array($cached['token'], $credentials['project_id']);

    $now = time();
    $claims = array(
        'iss' => $credentials['client_email'],
        'scope' => 'https://www.googleapis.com/auth/datastore',
        'aud' => 'https://oauth2.googleapis.com/token',
        'iat' => $now,
        'exp' => $now + 3600,
    );
    $unsigned = echelbee_b64url(wp_json_encode(array('alg' => 'RS256', 'typ' => 'JWT'))) . '.'
        . echelbee_b64url(wp_json_encode($claims));
    $privateKey = openssl_pkey_get_private($credentials['private_key']);
    if (!$privateKey || !openssl_sign($unsigned, $signature, $privateKey, OPENSSL_ALGO_SHA256)) {
        throw new RuntimeException('Could not sign the Firebase access request.');
    }
    $jwt = $unsigned . '.' . echelbee_b64url($signature);
    $response = wp_remote_post('https://oauth2.googleapis.com/token', array(
        'timeout' => 15,
        'headers' => array('Content-Type' => 'application/x-www-form-urlencoded'),
        'body' => array(
            'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
            'assertion' => $jwt,
        ),
    ));
    if (is_wp_error($response) || wp_remote_retrieve_response_code($response) < 200
        || wp_remote_retrieve_response_code($response) >= 300) {
        throw new RuntimeException('Google did not issue a Firestore access token.');
    }
    $tokenResponse = json_decode(wp_remote_retrieve_body($response), true);
    if (!is_array($tokenResponse) || empty($tokenResponse['access_token'])) {
        throw new RuntimeException('Google returned an invalid Firestore access token response.');
    }
    $lifetime = max(60, (int) ($tokenResponse['expires_in'] ?? 3600) - 120);
    set_transient($cacheKey, array('token' => $tokenResponse['access_token']), $lifetime);
    return array($tokenResponse['access_token'], $credentials['project_id']);
}

function echelbee_intake_rate_limit($ip, $requestId) {
    $directory = echelbee_intake_setting('RATE_LIMIT_DIRECTORY', sys_get_temp_dir() . '/echelbee-fsm-limits');
    if (!is_dir($directory) && !@mkdir($directory, 0700, true) && !is_dir($directory)) return null;
    $ipHash = hash('sha256', $ip);
    $handle = @fopen(rtrim($directory, '/\\') . DIRECTORY_SEPARATOR . $ipHash . '.json', 'c+');
    if (!$handle || !flock($handle, LOCK_EX)) return null;
    $contents = stream_get_contents($handle);
    $state = json_decode($contents ?: '{}', true);
    if (!is_array($state)) $state = array();
    $now = time();
    $day = gmdate('Y-m-d', $now);
    $sameRequest = isset($state['lastRequestId']) && hash_equals((string) $state['lastRequestId'], $requestId);
    $dailyCount = (($state['day'] ?? '') === $day) ? (int) ($state['count'] ?? 0) : 0;
    $allowed = $sameRequest || (
        ($now - (int) ($state['lastAcceptedAt'] ?? 0) >= 60)
        && $dailyCount < 10
    );
    if ($allowed && !$sameRequest) {
        $state = array('day' => $day, 'count' => $dailyCount + 1,
            'lastAcceptedAt' => $now, 'lastRequestId' => $requestId);
        rewind($handle);
        ftruncate($handle, 0);
        fwrite($handle, wp_json_encode($state));
        fflush($handle);
    }
    flock($handle, LOCK_UN);
    fclose($handle);
    return $allowed;
}

function echelbee_firestore_string($value) {
    return array('stringValue' => (string) $value);
}

function echelbee_firestore_decode_value($value) {
    if (!is_array($value)) return null;
    if (array_key_exists('stringValue', $value)) return $value['stringValue'];
    if (array_key_exists('booleanValue', $value)) return (bool) $value['booleanValue'];
    if (array_key_exists('integerValue', $value)) return (int) $value['integerValue'];
    if (array_key_exists('doubleValue', $value)) return (float) $value['doubleValue'];
    if (array_key_exists('nullValue', $value)) return null;
    if (isset($value['mapValue']['fields'])) {
        $result = array();
        foreach ($value['mapValue']['fields'] as $key => $entry) $result[$key] = echelbee_firestore_decode_value($entry);
        return $result;
    }
    if (isset($value['arrayValue']['values'])) {
        return array_map('echelbee_firestore_decode_value', $value['arrayValue']['values']);
    }
    return null;
}

function echelbee_machine_lookup_rate_limited() {
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    $key = 'eb_machine_lookup_' . substr(hash('sha256', $ip), 0, 32);
    $state = get_transient($key);
    $now = time();
    if (!is_array($state) || ($now - (int) ($state['started'] ?? 0)) >= 600) {
        set_transient($key, array('started' => $now, 'count' => 1), 10 * MINUTE_IN_SECONDS);
        return true;
    }
    if ((int) ($state['count'] ?? 0) >= 30) return false;
    $state['count'] = (int) ($state['count'] ?? 0) + 1;
    set_transient($key, $state, 10 * MINUTE_IN_SECONDS);
    return true;
}

function echelbee_machine_lookup_query($token, $projectId, $field, $organization, $collection = 'machines') {
    $url = 'https://firestore.googleapis.com/v1/projects/' . rawurlencode($projectId)
        . '/databases/(default)/documents:runQuery';
    $query = array('structuredQuery' => array(
        'from' => array(array('collectionId' => $collection)),
        'where' => array('fieldFilter' => array(
            'field' => array('fieldPath' => $field), 'op' => 'EQUAL', 'value' => echelbee_firestore_string($organization),
        )),
        'limit' => 100,
    ));
    $response = wp_remote_post($url, array(
        'timeout' => 12,
        'headers' => array('Authorization' => 'Bearer ' . $token, 'Content-Type' => 'application/json'),
        'body' => wp_json_encode($query),
    ));
    if (is_wp_error($response) || wp_remote_retrieve_response_code($response) < 200
        || wp_remote_retrieve_response_code($response) >= 300) {
        throw new RuntimeException('Saved machine lookup is unavailable.');
    }
    $rows = json_decode(wp_remote_retrieve_body($response), true);
    if (!is_array($rows)) throw new RuntimeException('Saved machine lookup returned invalid data.');
    return $rows;
}

function echelbee_validate_service_machine_selection($machineId, $organization, $address) {
    if (!is_string($machineId) || !preg_match('/^[A-Za-z0-9_-]{1,150}$/', $machineId)) return false;
    list($token, $projectId) = echelbee_firestore_access_token();
    $url = 'https://firestore.googleapis.com/v1/projects/' . rawurlencode($projectId)
        . '/databases/(default)/documents/machines/' . rawurlencode($machineId);
    $response = wp_remote_get($url, array('timeout' => 12, 'headers' => array('Authorization' => 'Bearer ' . $token)));
    if (is_wp_error($response) || wp_remote_retrieve_response_code($response) !== 200) return false;
    $document = json_decode(wp_remote_retrieve_body($response), true);
    if (!is_array($document) || !isset($document['fields'])) return false;
    $fields = array();
    foreach ($document['fields'] as $key => $value) $fields[$key] = echelbee_firestore_decode_value($value);
    if (!empty($fields['isDeleted']) || !empty($fields['mergedInto'])) return false;
    $normalize = function ($value) { return strtolower(trim(preg_replace('/\s+/u', ' ', (string) $value))); };
    return $normalize($fields['organizationName'] ?? $fields['customerName'] ?? '') === $normalize($organization)
        && $normalize($fields['siteAddress'] ?? '') === $normalize($address);
}

function echelbee_service_machine_options(WP_REST_Request $request) {
    if (!echelbee_machine_lookup_rate_limited()) {
        return new WP_Error('rate_limited', 'Please wait before checking saved machines again.', array('status' => 429));
    }
    $proxy = wp_remote_post(home_url('/fsm-api/v1/public/service-machine-options'), array(
        'timeout' => 15,
        'headers' => array('Content-Type' => 'application/json'),
        'body' => wp_json_encode($request->get_json_params()),
    ));
    if (is_wp_error($proxy)) return new WP_Error('lookup_unavailable', 'Saved machine lookup is temporarily unavailable.', array('status' => 503));
    $proxyCode = (int) wp_remote_retrieve_response_code($proxy);
    $proxyBody = json_decode(wp_remote_retrieve_body($proxy), true);
    if ($proxyCode < 200 || $proxyCode >= 300 || !is_array($proxyBody)) {
        return new WP_Error('lookup_unavailable', 'Saved machine lookup is temporarily unavailable.', array('status' => 503));
    }
    return new WP_REST_Response($proxyBody, 200);
    $input = $request->get_json_params();
    $organization = sanitize_text_field(substr(trim((string) ($input['organizationName'] ?? '')), 0, 150));
    $address = sanitize_text_field(substr(trim((string) ($input['organizationAddress'] ?? '')), 0, 500));
    $contactName = sanitize_text_field(substr(trim((string) ($input['contactName'] ?? '')), 0, 150));
    $phone = preg_replace('/\D+/', '', (string) ($input['contactNumber'] ?? ''));
    if ($organization === '' && (strlen($contactName) < 2 || strlen($phone) < 7 || strlen($phone) > 15)) return new WP_REST_Response(array('organization' => '', 'organizations' => array(), 'machines' => array()), 200);
    $normalizeName = function ($value) {
        return strtolower(trim(preg_replace('/\s+/u', ' ', (string) $value)));
    };
    $normalizePhone = function ($value) {
        $digits = preg_replace('/\D+/', '', (string) $value);
        return strlen($digits) >= 10 ? substr($digits, -10) : $digits;
    };
    try {
        list($token, $projectId) = echelbee_firestore_access_token();
        if ($organization === '') {
            $organizations = array();
            $phoneValues = array_values(array_unique(array((string) ($input['contactNumber'] ?? ''), $phone)));
            foreach (array('customers', 'machines') as $collection) {
                foreach ($phoneValues as $phoneValue) {
                    $field = $collection === 'customers' ? 'phone' : 'contactPhone';
                    foreach (echelbee_machine_lookup_query($token, $projectId, $field, $phoneValue, $collection) as $row) {
                        if (empty($row['document']['fields'])) continue;
                        $fields = array();
                        foreach ($row['document']['fields'] as $key => $value) $fields[$key] = echelbee_firestore_decode_value($value);
                        if (!empty($fields['isDeleted']) || !empty($fields['mergedInto'])) continue;
                        $contacts = array(array('name' => $fields['contactName'] ?? '', 'phone' => $fields['phone'] ?? $fields['contactPhone'] ?? ''));
                        foreach (is_array($fields['contactPersons'] ?? null) ? $fields['contactPersons'] : array() as $person) if (is_array($person)) $contacts[] = $person;
                        $matched = false;
                        foreach ($contacts as $person) {
                            if ($normalizeName($person['name'] ?? '') === $normalizeName($contactName)
                                && $normalizePhone($person['phone'] ?? '') === $normalizePhone($phone)) { $matched = true; break; }
                        }
                        if (!$matched) continue;
                        $name = (string) ($fields['organizationName'] ?? $fields['name'] ?? $fields['customerName'] ?? '');
                        if ($name !== '') $organizations[$normalizeName($name)] = $name;
                    }
                }
            }
            natcasesort($organizations);
            return new WP_REST_Response(array('organization' => '', 'organizations' => array_values(array_slice($organizations, 0, 30)), 'machines' => array()), 200);
        }
        if (strlen($address) < 4) return new WP_REST_Response(array('organization' => '', 'organizations' => array(), 'machines' => array()), 200);
        $rows = array_merge(
            echelbee_machine_lookup_query($token, $projectId, 'organizationName', $organization),
            echelbee_machine_lookup_query($token, $projectId, 'customerName', $organization)
        );
        $machines = array();
        $seen = array();
        $seenSerials = array();
        foreach ($rows as $row) {
            if (empty($row['document']['name']) || !isset($row['document']['fields'])) continue;
            $fields = array();
            foreach ($row['document']['fields'] as $key => $value) $fields[$key] = echelbee_firestore_decode_value($value);
            if (!empty($fields['isDeleted']) || !empty($fields['mergedInto'])) continue;
            $storedName = $fields['organizationName'] ?? $fields['customerName'] ?? '';
            if ($normalizeName($storedName) !== $normalizeName($organization)) continue;
            if ($normalizeName($fields['siteAddress'] ?? '') !== $normalizeName($address)) continue;
            $id = substr((string) $row['document']['name'], strrpos((string) $row['document']['name'], '/') + 1);
            $serialNumber = (string) ($fields['serialNumber'] ?? '');
            $serialKey = strtoupper(preg_replace('/\s+/u', '', $serialNumber));
            if (isset($seen[$id]) || ($serialKey !== '' && isset($seenSerials[$serialKey]))) continue;
            $seen[$id] = true;
            if ($serialKey !== '') $seenSerials[$serialKey] = true;
            $machines[] = array(
                'id' => $id,
                'organizationName' => (string) $storedName,
                'machineMake' => (string) ($fields['machineMake'] ?? $fields['brand'] ?? $fields['manufacturer'] ?? ''),
                'machineName' => (string) ($fields['model'] ?? $fields['machineName'] ?? ''),
                'serialNumber' => $serialNumber,
                'department' => (string) ($fields['department'] ?? ''),
                'address' => (string) ($fields['siteAddress'] ?? ''),
                'location' => (string) ($fields['location'] ?? ''),
            );
        }
        usort($machines, function ($a, $b) {
            return strcasecmp($a['machineMake'] . ' ' . $a['machineName'] . ' ' . $a['serialNumber'], $b['machineMake'] . ' ' . $b['machineName'] . ' ' . $b['serialNumber']);
        });
        return new WP_REST_Response(array('organization' => $machines ? $organization : '', 'organizations' => $machines ? array($organization) : array(), 'machines' => array_slice($machines, 0, 100)), 200);
    } catch (Throwable $error) {
        error_log('[Echelbee FSM machine lookup] ' . substr(preg_replace('/[\r\n\t]+/', ' ', $error->getMessage()), 0, 160));
        return new WP_Error('lookup_unavailable', 'Saved machine lookup is unavailable.', array('status' => 503));
    }
}

add_action('rest_api_init', function () {
    register_rest_route('echelbee/v1', '/service-machine-options', array(
        'methods' => 'POST', 'callback' => 'echelbee_service_machine_options', 'permission_callback' => '__return_true',
    ));
});

add_action('wp_enqueue_scripts', function () {
    $relative = 'mu-plugins/echelbee-service-machine-form.js';
    $path = trailingslashit(WP_CONTENT_DIR) . $relative;
    if (is_readable($path)) {
        wp_enqueue_script('echelbee-service-machine-form', content_url($relative), array(), (string) filemtime($path), true);
    }
});

function echelbee_service_call_number($requestId) {
    global $wpdb;
    $table = $wpdb->prefix . 'echelbee_service_numbers';
    if (get_option('echelbee_service_numbering_ready') !== '1') {
        $created = $wpdb->query("CREATE TABLE IF NOT EXISTS `{$table}` (
            number BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            request_id VARCHAR(36) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
            PRIMARY KEY (number),
            UNIQUE KEY request_id (request_id)
        ) ENGINE=InnoDB");
        if ($created === false) throw new RuntimeException('Could not initialize service numbering.');
        update_option('echelbee_service_numbering_ready', '1', false);
    }

    $lookup = $wpdb->prepare("SELECT number FROM `{$table}` WHERE request_id = %s", $requestId);
    $existing = $wpdb->get_var($lookup);
    if ($existing !== null) return 'Echelbee_SC_' . $existing;

    // Allocate under one database lock so concurrent workers and duplicate
    // deliveries cannot claim another number for a request already recorded.
    $lockName = 'echelbee_sc_' . substr(hash('sha256', DB_NAME . '.' . $table), 0, 40);
    $acquired = $wpdb->get_var($wpdb->prepare('SELECT GET_LOCK(%s, 5)', $lockName));
    if ((string) $acquired !== '1') throw new RuntimeException('Service numbering is busy.');
    try {
        $existing = $wpdb->get_var($lookup);
        if ($existing !== null) return 'Echelbee_SC_' . $existing;
        if ($wpdb->last_error !== '' ||
            $wpdb->insert($table, array('request_id' => $requestId), array('%s')) !== 1) {
            throw new RuntimeException('Could not allocate a service number.');
        }
        return 'Echelbee_SC_' . $wpdb->insert_id;
    } finally {
        $wpdb->get_var($wpdb->prepare('SELECT RELEASE_LOCK(%s)', $lockName));
    }
}

function echelbee_create_service_ticket($requestId, $payload) {
    $name = $payload['name'];
    $location = $payload['location'];
    $address = $payload['address'] ?? '';
    list($token, $projectId) = echelbee_firestore_access_token();
    if (!preg_match('/^[a-z0-9-]+$/i', $projectId)) {
        throw new RuntimeException('Firebase project identifier is invalid.');
    }
    $now = gmdate('Y-m-d\TH:i:s\Z');
    $fields = array(
        'workType' => echelbee_firestore_string('service'),
        'source' => echelbee_firestore_string('website_service_form'),
        'serviceCallNumber' => echelbee_firestore_string($payload['serviceCallNumber']),
        'title' => echelbee_firestore_string('Service call - ' . $name),
        'customerName' => echelbee_firestore_string($name),
        'organizationName' => echelbee_firestore_string($name),
        'customerEmail' => echelbee_firestore_string($payload['email']),
        'customerPhone' => echelbee_firestore_string($payload['phone']),
        'address' => echelbee_firestore_string($address !== '' ? $address : $location),
        'location' => echelbee_firestore_string($location),
        'department' => echelbee_firestore_string($payload['department'] ?? ''),
        'contactPerson' => echelbee_firestore_string($payload['contact'] ?? ''),
        'machineBrand' => echelbee_firestore_string($payload['make'] ?? ''),
        'machineModel' => echelbee_firestore_string($payload['model'] ?? ''),
        'machineSerialNumber' => echelbee_firestore_string($payload['serial'] ?? ''),
        'description' => echelbee_firestore_string($payload['issue']),
        'machineId' => echelbee_firestore_string($payload['machineId']),
        'distanceFromJaipurKm' => array('nullValue' => null),
        'tatHours' => array('nullValue' => null),
        'dueAt' => array('nullValue' => null),
        'isDeleted' => array('booleanValue' => false),
        'assignmentRequired' => array('booleanValue' => true),
        'assignedEngineerUids' => array('arrayValue' => array('values' => array())),
        'assignedToUid' => echelbee_firestore_string(''),
        'status' => echelbee_firestore_string('unassigned'),
        'createdAt' => array('timestampValue' => $now),
        'updatedAt' => array('timestampValue' => $now),
    );
    $url = 'https://firestore.googleapis.com/v1/projects/' . rawurlencode($projectId)
        . '/databases/(default)/documents/serviceCalls?documentId=' . rawurlencode($requestId);
    $response = wp_remote_post($url, array(
        'timeout' => 20,
        'headers' => array(
            'Authorization' => 'Bearer ' . $token,
            'Content-Type' => 'application/json',
        ),
        'body' => wp_json_encode(array('fields' => $fields)),
    ));
    if (is_wp_error($response)) throw new RuntimeException('Firestore could not be reached.');
    $code = wp_remote_retrieve_response_code($response);
    if ($code === 409) return 'duplicate';
    if ($code < 200 || $code >= 300) {
        error_log('[Echelbee FSM intake] Firestore create failed with HTTP ' . (int) $code . '.');
        throw new RuntimeException('Firestore did not accept the service request.');
    }
    return 'created';
}

function echelbee_queue_service_request($requestId, array $payload) {
    $option = 'echelbee_intake_' . $requestId;
    if (get_transient('echelbee_delivered_' . $requestId)) return true;
    $created = add_option($option, array(
        'payload' => $payload,
        'attempts' => 0,
        'ticketRecorded' => false,
        'mailAccepted' => false,
    ), '', false);
    $args = array($requestId);
    if (wp_next_scheduled('echelbee_process_service_request', $args) !== false) return true;
    $scheduled = wp_schedule_single_event(time(), 'echelbee_process_service_request', $args, true);
    if ($scheduled === true || wp_next_scheduled('echelbee_process_service_request', $args) !== false) {
        return true;
    }
    if ($created) delete_option($option);
    return false;
}

add_action('echelbee_process_service_request', 'echelbee_deliver_service_request');

function echelbee_deliver_service_request($requestId) {
    if (!is_string($requestId) || !preg_match('/^web_[a-f0-9]{32}$/', $requestId)) return;
    $option = 'echelbee_intake_' . $requestId;
    $directory = echelbee_intake_setting('RATE_LIMIT_DIRECTORY', sys_get_temp_dir() . '/echelbee-fsm-limits');
    if (!is_dir($directory) && !@mkdir($directory, 0700, true) && !is_dir($directory)) return;
    $lock = @fopen($directory . DIRECTORY_SEPARATOR . $requestId . '.lock', 'c');
    if (!$lock) return;
    if (!flock($lock, LOCK_EX | LOCK_NB)) {
        fclose($lock);
        return;
    }

    try {
        $job = get_option($option);
        if (!is_array($job) || !is_array($job['payload'] ?? null)) return;
        $payload = $job['payload'];
        $job['attempts'] = (int) $job['attempts'] + 1;
        $retry = min(3600, 60 * (2 ** min(6, $job['attempts'] - 1)));
        $args = array($requestId);
        if (wp_next_scheduled('echelbee_process_service_request', $args) === false) {
            // Register the next try first so a stalled outbound connection leaves a pending job.
            wp_schedule_single_event(time() + $retry + 600, 'echelbee_process_service_request', $args);
        }
        update_option($option, $job, false);

        try {
            $payload['serviceCallNumber'] = echelbee_service_call_number($requestId);
        } catch (Throwable $error) {
            if ($job['attempts'] >= 12) wp_clear_scheduled_hook('echelbee_process_service_request', $args);
            error_log('[Echelbee service intake] Could not number request: ' . $requestId);
            return;
        }

        if (!$job['ticketRecorded']) {
            try {
                echelbee_create_service_ticket($requestId, $payload);
                $job['ticketRecorded'] = true;
                update_option($option, $job, false);
            } catch (Throwable $error) {
                error_log('[Echelbee service intake] Ticket will be retried: ' . $requestId);
            }
        }
        if (!$job['mailAccepted']) {
            try {
                $publicNumber = $payload['serviceCallNumber'];
                $message = str_replace("\nFSM work order: {$requestId}\n", "\n", $payload['message']);
                $job['mailAccepted'] = wp_mail(
                    $payload['to'], $payload['subject'], "FSM work order: {$publicNumber}\n\n" . $message
                );
                update_option($option, $job, false);
            } catch (Throwable $error) {
                error_log('[Echelbee service intake] Mail transport error: ' . $requestId);
            }
        }
        if ($job['ticketRecorded'] && $job['mailAccepted']) {
            set_transient('echelbee_delivered_' . $requestId, true, DAY_IN_SECONDS);
            delete_option($option);
            wp_clear_scheduled_hook('echelbee_process_service_request', $args);
        } elseif ($job['attempts'] >= 12) {
            // Retain the request for support review rather than dropping it.
            wp_clear_scheduled_hook('echelbee_process_service_request', $args);
            error_log('[Echelbee service intake] Manual review required: ' . $requestId);
        }
    } finally {
        flock($lock, LOCK_UN);
        fclose($lock);
    }
}
