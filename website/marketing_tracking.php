<?php
// Privacy-first marketing attribution helpers. This stores anonymous, consented
// traffic and conversion events only; it never stores submitted form contents.

function ebMarketingEnsureSchema(PDO $pdo) {
    $columns = array(
        'utm_source' => "VARCHAR(120) NOT NULL DEFAULT ''",
        'utm_medium' => "VARCHAR(120) NOT NULL DEFAULT ''",
        'utm_campaign' => "VARCHAR(180) NOT NULL DEFAULT ''",
        'utm_content' => "VARCHAR(180) NOT NULL DEFAULT ''",
        'utm_term' => "VARCHAR(180) NOT NULL DEFAULT ''"
    );
    $existing = array();
    foreach ($pdo->query('SHOW COLUMNS FROM visitor_logs')->fetchAll(PDO::FETCH_ASSOC) as $column) {
        $existing[$column['Field']] = true;
    }
    foreach ($columns as $name => $definition) {
        if (!isset($existing[$name])) $pdo->exec("ALTER TABLE visitor_logs ADD COLUMN $name $definition");
    }
    $pdo->exec("CREATE TABLE IF NOT EXISTS marketing_events (
        id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
        visitor_id CHAR(36) NOT NULL,
        event_type VARCHAR(32) NOT NULL,
        page VARCHAR(500) NOT NULL DEFAULT '/',
        referrer VARCHAR(250) NOT NULL DEFAULT '',
        utm_source VARCHAR(120) NOT NULL DEFAULT '',
        utm_medium VARCHAR(120) NOT NULL DEFAULT '',
        utm_campaign VARCHAR(180) NOT NULL DEFAULT '',
        utm_content VARCHAR(180) NOT NULL DEFAULT '',
        utm_term VARCHAR(180) NOT NULL DEFAULT '',
        occurred_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        INDEX idx_marketing_time (occurred_at),
        INDEX idx_marketing_source (utm_source, utm_medium),
        INDEX idx_marketing_visitor (visitor_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
}

function ebMarketingConsentAllowed() {
    $raw = isset($_COOKIE['cookieadmin_consent']) ? $_COOKIE['cookieadmin_consent'] : '';
    $consent = is_string($raw) ? json_decode($raw, true) : null;
    return is_array($consent)
        && (!isset($consent['reject']) || (string)$consent['reject'] !== 'true')
        && ((isset($consent['accept']) && (string)$consent['accept'] === 'true')
            || (isset($consent['analytics']) && (string)$consent['analytics'] === 'true'));
}

function ebMarketingClean($value, $maxLength) {
    if (!is_scalar($value)) return '';
    $value = preg_replace('/[\x00-\x1F\x7F]/u', '', trim((string)$value));
    return substr($value, 0, $maxLength);
}

function ebMarketingVisitorId($value) {
    $value = strtolower(trim((string)$value));
    return preg_match('/^[a-f0-9-]{36}$/', $value) ? $value : '';
}

function ebMarketingPagePath($value) {
    $parts = parse_url((string)$value);
    $path = isset($parts['path']) ? $parts['path'] : '/';
    return '/' . ltrim(substr($path, 0, 490), '/');
}

function ebMarketingReferrerHost($value, $allowedHosts) {
    if (!$value) return '';
    $host = parse_url((string)$value, PHP_URL_HOST);
    if (!is_string($host) || preg_match('/[^a-z0-9.-]/i', $host)) return '';
    if (in_array(strtolower($host), $allowedHosts, true)) return '';
    return substr($host, 0, 250);
}

function ebMarketingAttribution($source) {
    $fields = array(
        'utm_source' => 120, 'utm_medium' => 120, 'utm_campaign' => 180,
        'utm_content' => 180, 'utm_term' => 180
    );
    $result = array();
    foreach ($fields as $key => $max) $result[$key] = ebMarketingClean(isset($source[$key]) ? $source[$key] : '', $max);
    return $result;
}

function ebMarketingRecordEvent(PDO $pdo, $visitorId, $eventType, $page, $referrer, $attribution) {
    $allowed = array('contact_lead', 'service_lead', 'phone_click', 'whatsapp_click', 'email_click', 'cta_click');
    if (!in_array($eventType, $allowed, true) || !$visitorId) return false;
    ebMarketingEnsureSchema($pdo);
    $a = ebMarketingAttribution($attribution);
    $stmt = $pdo->prepare("INSERT INTO marketing_events
        (visitor_id,event_type,page,referrer,utm_source,utm_medium,utm_campaign,utm_content,utm_term)
        VALUES (?,?,?,?,?,?,?,?,?)");
    return $stmt->execute(array(
        $visitorId, $eventType, ebMarketingPagePath($page), ebMarketingClean($referrer, 250),
        $a['utm_source'], $a['utm_medium'], $a['utm_campaign'], $a['utm_content'], $a['utm_term']
    ));
}
