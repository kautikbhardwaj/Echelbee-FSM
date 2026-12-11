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
        'customerEmail' => echelbee_firestore_string($payload['email']),
        'customerPhone' => echelbee_firestore_string($payload['phone']),
        'address' => echelbee_firestore_string($address !== '' ? $address : $location),
        'location' => echelbee_firestore_string($location),
        'contactPerson' => echelbee_firestore_string($payload['contact'] ?? ''),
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
