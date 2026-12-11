<?php
/**
 * Read-only Google Analytics 4 and Search Console reporting for the admin portal.
 * OAuth secrets and refresh tokens are server-side only. API output is cached
 * briefly so dashboard refreshes do not repeatedly spend Google API quota.
 */

function ebGoogleSetting($name) {
    $value = getenv($name);
    if (is_string($value) && $value !== '') return $value;
    static $env = null;
    if ($env === null) {
        $env = array();
        $path = __DIR__ . '/.env';
        if (is_file($path) && is_readable($path)) {
            $parsed = @parse_ini_file($path, false, INI_SCANNER_RAW);
            if (is_array($parsed)) $env = $parsed;
        }
    }
    return isset($env[$name]) ? trim((string)$env[$name]) : '';
}

function ebGoogleConfig() {
    return array(
        'client_id' => ebGoogleSetting('GOOGLE_REPORTING_CLIENT_ID'),
        'client_secret' => ebGoogleSetting('GOOGLE_REPORTING_CLIENT_SECRET'),
        'token_key' => ebGoogleSetting('GOOGLE_REPORTING_TOKEN_KEY'),
        'property_id' => '530535502',
        'search_console_site' => 'https://echelbee.in/',
        'redirect_uri' => 'https://echelbee.in/google-reporting-callback.php',
    );
}

function ebGoogleEnsureSchema($pdo) {
    $pdo->exec("CREATE TABLE IF NOT EXISTS google_reporting_connection (
        id TINYINT UNSIGNED NOT NULL PRIMARY KEY,
        refresh_token_enc MEDIUMTEXT NOT NULL,
        granted_scopes TEXT NOT NULL,
        connected_by_uid VARCHAR(128) NOT NULL,
        connected_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS google_reporting_oauth_states (
        state_hash CHAR(64) NOT NULL PRIMARY KEY,
        requested_by_uid VARCHAR(128) NOT NULL,
        expires_at DATETIME NOT NULL,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        INDEX idx_google_oauth_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS google_reporting_cache (
        cache_key VARCHAR(64) NOT NULL PRIMARY KEY,
        payload MEDIUMTEXT NOT NULL,
        fetched_at DATETIME NOT NULL,
        INDEX idx_google_reporting_cache_time (fetched_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
}

function ebGoogleHttp($url, $method, $headers, $body, $formEncoded = false) {
    if (!function_exists('curl_init')) return array('status' => 0, 'json' => null);
    $handle = curl_init($url);
    $requestHeaders = $headers;
    if ($formEncoded) $requestHeaders[] = 'Content-Type: application/x-www-form-urlencoded';
    else if ($body !== null) $requestHeaders[] = 'Content-Type: application/json';
    curl_setopt_array($handle, array(
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CUSTOMREQUEST => $method,
        CURLOPT_HTTPHEADER => $requestHeaders,
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_TIMEOUT => 20,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
    ));
    if ($body !== null) {
        curl_setopt($handle, CURLOPT_POSTFIELDS, $formEncoded ? http_build_query($body) : json_encode($body));
    }
    $responseBody = curl_exec($handle);
    $status = (int)curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    curl_close($handle);
    $json = is_string($responseBody) ? json_decode($responseBody, true) : null;
    return array('status' => $status, 'json' => is_array($json) ? $json : null);
}

function ebGoogleTokenKey($config) {
    if (!is_string($config['token_key']) || strlen($config['token_key']) < 32) return false;
    return hash('sha256', $config['token_key'], true);
}

function ebGoogleEncrypt($plain, $config) {
    $key = ebGoogleTokenKey($config);
    if ($key === false || !function_exists('openssl_encrypt')) return false;
    $iv = random_bytes(12);
    $tag = '';
    $cipher = openssl_encrypt($plain, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag, '', 16);
    if (!is_string($cipher) || strlen($tag) !== 16) return false;
    return 'v1.' . base64_encode($iv . $tag . $cipher);
}

function ebGoogleDecrypt($payload, $config) {
    $key = ebGoogleTokenKey($config);
    if ($key === false || !function_exists('openssl_decrypt') || strpos($payload, 'v1.') !== 0) return false;
    $raw = base64_decode(substr($payload, 3), true);
    if (!is_string($raw) || strlen($raw) < 29) return false;
    $iv = substr($raw, 0, 12);
    $tag = substr($raw, 12, 16);
    $cipher = substr($raw, 28);
    $plain = openssl_decrypt($cipher, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag);
    return is_string($plain) ? $plain : false;
}

function ebGoogleConnection($pdo) {
    $query = $pdo->query("SELECT refresh_token_enc, granted_scopes, connected_at FROM google_reporting_connection WHERE id = 1 LIMIT 1");
    $row = $query ? $query->fetch(PDO::FETCH_ASSOC) : false;
    return is_array($row) ? $row : null;
}

function ebGoogleStatus($pdo) {
    $config = ebGoogleConfig();
    ebGoogleEnsureSchema($pdo);
    $configured = $config['client_id'] !== '' && $config['client_secret'] !== '' && ebGoogleTokenKey($config) !== false;
    $connection = ebGoogleConnection($pdo);
    if (!$configured) return array('status' => 'not_configured', 'configured' => false, 'connected' => false);
    if (!$connection) return array('status' => 'not_connected', 'configured' => true, 'connected' => false);
    return array(
        'status' => 'connected',
        'configured' => true,
        'connected' => true,
        'connectedAt' => $connection['connected_at'],
        'scope' => $connection['granted_scopes'],
    );
}

function ebGoogleCreateAuthorizationUrl($pdo, $adminUid) {
    $config = ebGoogleConfig();
    ebGoogleEnsureSchema($pdo);
    if ($config['client_id'] === '' || $config['client_secret'] === '' || ebGoogleTokenKey($config) === false) {
        return array('status' => 'not_configured', 'error' => 'Google reporting credentials are not configured on the server.');
    }
    $state = bin2hex(random_bytes(32));
    $pdo->prepare("DELETE FROM google_reporting_oauth_states WHERE expires_at < NOW()")->execute();
    $pdo->prepare("INSERT INTO google_reporting_oauth_states (state_hash, requested_by_uid, expires_at) VALUES (?, ?, DATE_ADD(NOW(), INTERVAL 10 MINUTE))")
        ->execute(array(hash('sha256', $state), $adminUid));
    $connection = ebGoogleConnection($pdo);
    $params = array(
        'client_id' => $config['client_id'],
        'redirect_uri' => $config['redirect_uri'],
        'response_type' => 'code',
        'scope' => 'https://www.googleapis.com/auth/analytics.readonly https://www.googleapis.com/auth/webmasters.readonly',
        'access_type' => 'offline',
        'include_granted_scopes' => 'true',
        'state' => $state,
    );
    if (!$connection) $params['prompt'] = 'consent';
    return array('status' => 'ready', 'authorizationUrl' => 'https://accounts.google.com/o/oauth2/v2/auth?' . http_build_query($params));
}

function ebGoogleCompleteAuthorization($pdo, $state, $code) {
    $config = ebGoogleConfig();
    ebGoogleEnsureSchema($pdo);
    if ($config['client_id'] === '' || $config['client_secret'] === '' || ebGoogleTokenKey($config) === false) return false;
    $stateHash = hash('sha256', $state);
    $stateQuery = $pdo->prepare("SELECT requested_by_uid FROM google_reporting_oauth_states WHERE state_hash = ? AND expires_at > NOW() LIMIT 1");
    $stateQuery->execute(array($stateHash));
    $stateRow = $stateQuery->fetch(PDO::FETCH_ASSOC);
    if (!is_array($stateRow)) return false;
    $pdo->prepare("DELETE FROM google_reporting_oauth_states WHERE state_hash = ?")->execute(array($stateHash));

    $tokenResponse = ebGoogleHttp('https://oauth2.googleapis.com/token', 'POST', array('Accept: application/json'), array(
        'code' => $code,
        'client_id' => $config['client_id'],
        'client_secret' => $config['client_secret'],
        'redirect_uri' => $config['redirect_uri'],
        'grant_type' => 'authorization_code',
    ), true);
    $token = $tokenResponse['json'];
    if ($tokenResponse['status'] < 200 || $tokenResponse['status'] >= 300 || !is_array($token) || empty($token['refresh_token'])) return false;
    $scopes = isset($token['scope']) ? (string)$token['scope'] : 'https://www.googleapis.com/auth/analytics.readonly https://www.googleapis.com/auth/webmasters.readonly';
    if (strpos($scopes, 'https://www.googleapis.com/auth/analytics.readonly') === false
        || strpos($scopes, 'https://www.googleapis.com/auth/webmasters.readonly') === false) return false;
    $encrypted = ebGoogleEncrypt((string)$token['refresh_token'], $config);
    if (!is_string($encrypted)) return false;
    $pdo->prepare("INSERT INTO google_reporting_connection (id, refresh_token_enc, granted_scopes, connected_by_uid, connected_at, updated_at)
        VALUES (1, ?, ?, ?, NOW(), NOW())
        ON DUPLICATE KEY UPDATE refresh_token_enc = VALUES(refresh_token_enc), granted_scopes = VALUES(granted_scopes), connected_by_uid = VALUES(connected_by_uid), connected_at = NOW(), updated_at = NOW()")
        ->execute(array($encrypted, $scopes, (string)$stateRow['requested_by_uid']));
    $pdo->exec("DELETE FROM google_reporting_cache");
    return true;
}

function ebGoogleAccessToken($pdo, $config, $connection) {
    $refreshToken = ebGoogleDecrypt((string)$connection['refresh_token_enc'], $config);
    if (!is_string($refreshToken) || $refreshToken === '') return false;
    $response = ebGoogleHttp('https://oauth2.googleapis.com/token', 'POST', array('Accept: application/json'), array(
        'client_id' => $config['client_id'],
        'client_secret' => $config['client_secret'],
        'refresh_token' => $refreshToken,
        'grant_type' => 'refresh_token',
    ), true);
    if ($response['status'] < 200 || $response['status'] >= 300 || !is_array($response['json']) || empty($response['json']['access_token'])) return false;
    return (string)$response['json']['access_token'];
}

function ebGoogleApiPost($url, $accessToken, $body) {
    return ebGoogleHttp($url, 'POST', array('Authorization: Bearer ' . $accessToken, 'Accept: application/json'), $body, false);
}

function ebGoogleGaMetrics($accessToken, $propertyId, $startDate, $endDate) {
    $url = 'https://analyticsdata.googleapis.com/v1beta/properties/' . rawurlencode($propertyId) . ':runReport';
    $response = ebGoogleApiPost($url, $accessToken, array(
        'dateRanges' => array(array('startDate' => $startDate, 'endDate' => $endDate)),
        'metrics' => array(array('name' => 'activeUsers'), array('name' => 'sessions'), array('name' => 'screenPageViews')),
    ));
    if ($response['status'] < 200 || $response['status'] >= 300 || !is_array($response['json'])) return false;
    $values = $response['json']['rows'][0]['metricValues'] ?? array();
    return array(
        'activeUsers' => (int)($values[0]['value'] ?? 0),
        'sessions' => (int)($values[1]['value'] ?? 0),
        'pageViews' => (int)($values[2]['value'] ?? 0),
    );
}

function ebGoogleSearchMetrics($accessToken, $siteUrl, $startDate, $endDate) {
    $url = 'https://www.googleapis.com/webmasters/v3/sites/' . rawurlencode($siteUrl) . '/searchAnalytics/query';
    $response = ebGoogleApiPost($url, $accessToken, array(
        'startDate' => $startDate,
        'endDate' => $endDate,
        'type' => 'web',
        'rowLimit' => 1,
    ));
    if ($response['status'] < 200 || $response['status'] >= 300 || !is_array($response['json'])) return false;
    $row = $response['json']['rows'][0] ?? array();
    return array(
        'clicks' => (int)($row['clicks'] ?? 0),
        'impressions' => (int)($row['impressions'] ?? 0),
        'ctr' => (float)($row['ctr'] ?? 0),
        'averagePosition' => (float)($row['position'] ?? 0),
    );
}

function ebGoogleFetchReports($pdo) {
    $status = ebGoogleStatus($pdo);
    if (!$status['connected']) return $status;
    $cacheKey = 'aggregate-28d-v1';
    $cache = $pdo->prepare("SELECT payload, fetched_at FROM google_reporting_cache WHERE cache_key = ? AND fetched_at >= DATE_SUB(NOW(), INTERVAL 20 MINUTE) LIMIT 1");
    $cache->execute(array($cacheKey));
    $cached = $cache->fetch(PDO::FETCH_ASSOC);
    if (is_array($cached)) {
        $payload = json_decode((string)$cached['payload'], true);
        if (is_array($payload)) {
            $payload['fetchedAt'] = $cached['fetched_at'];
            return array_merge($status, array('report' => $payload));
        }
    }

    $config = ebGoogleConfig();
    $connection = ebGoogleConnection($pdo);
    $accessToken = ebGoogleAccessToken($pdo, $config, $connection);
    if (!is_string($accessToken)) return array('status' => 'reconnect_required', 'configured' => true, 'connected' => false, 'error' => 'Google authorization has expired. Reconnect the reporting account.');

    $gaCurrent = ebGoogleGaMetrics($accessToken, $config['property_id'], '30daysAgo', 'yesterday');
    $gaPrevious = ebGoogleGaMetrics($accessToken, $config['property_id'], '60daysAgo', '31daysAgo');

    $pacific = new DateTimeZone('America/Los_Angeles');
    $todayPacific = new DateTimeImmutable('today', $pacific);
    $scEnd = $todayPacific->modify('-3 days');
    $scStart = $scEnd->modify('-27 days');
    $scPreviousEnd = $scStart->modify('-1 day');
    $scPreviousStart = $scPreviousEnd->modify('-27 days');
    $scCurrent = ebGoogleSearchMetrics($accessToken, $config['search_console_site'], $scStart->format('Y-m-d'), $scEnd->format('Y-m-d'));
    $scPrevious = ebGoogleSearchMetrics($accessToken, $config['search_console_site'], $scPreviousStart->format('Y-m-d'), $scPreviousEnd->format('Y-m-d'));

    if (!is_array($gaCurrent) || !is_array($gaPrevious) || !is_array($scCurrent) || !is_array($scPrevious)) {
        return array('status' => 'report_error', 'configured' => true, 'connected' => true, 'error' => 'Google accepted the connection, but a reporting API did not return data. Check that Analytics Data API and Search Console API are enabled and the account can read both properties.');
    }
    $payload = array(
        'analytics' => array('current' => $gaCurrent, 'previous' => $gaPrevious, 'currentRange' => 'last 30 complete days', 'previousRange' => 'previous 30 complete days'),
        'searchConsole' => array(
            'current' => $scCurrent,
            'previous' => $scPrevious,
            'currentRange' => $scStart->format('Y-m-d') . ' to ' . $scEnd->format('Y-m-d'),
            'previousRange' => $scPreviousStart->format('Y-m-d') . ' to ' . $scPreviousEnd->format('Y-m-d'),
        ),
    );
    $pdo->prepare("INSERT INTO google_reporting_cache (cache_key, payload, fetched_at) VALUES (?, ?, NOW()) ON DUPLICATE KEY UPDATE payload = VALUES(payload), fetched_at = NOW()")
        ->execute(array($cacheKey, json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES)));
    return array('status' => 'connected', 'configured' => true, 'connected' => true, 'connectedAt' => $status['connectedAt'], 'scope' => $status['scope'], 'report' => $payload, 'fetchedAt' => date('Y-m-d H:i:s'));
}
