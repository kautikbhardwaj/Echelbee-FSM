<?php
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/google_reporting.php';
define('FIREBASE_PROJECT_ID', 'ech-el-bee-fsm');
define('FIREBASE_WEB_API_KEY', 'AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I');

header('Content-Type: application/json; charset=utf-8');
header('Vary: Origin');
$requestOrigin = isset($_SERVER['HTTP_ORIGIN']) ? $_SERVER['HTTP_ORIGIN'] : '';
$allowedOrigins = array('https://echelbee.in', 'https://www.echelbee.in', 'http://localhost:8080', 'http://127.0.0.1:8080');
if (in_array($requestOrigin, $allowedOrigins, true)) {
    header('Access-Control-Allow-Origin: ' . $requestOrigin);
}
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Authorization, Content-Type');
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}

function resp($code, $data) {
    http_response_code($code);
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function db() {
    static $pdo = null;
    if ($pdo !== null) return $pdo;
    try {
        $pdo = new PDO(
            'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
            DB_USER,
            DB_PASS,
            array(
                PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC
            )
        );
        $pdo->exec("CREATE TABLE IF NOT EXISTS visitor_logs (
            id INT AUTO_INCREMENT PRIMARY KEY,
            ip VARCHAR(45) NOT NULL,
            country VARCHAR(100) DEFAULT '',
            country_code VARCHAR(5) DEFAULT '',
            region VARCHAR(100) DEFAULT '',
            city VARCHAR(100) DEFAULT '',
            isp VARCHAR(250) DEFAULT '',
            lat DECIMAL(9,6) DEFAULT NULL,
            lon DECIMAL(9,6) DEFAULT NULL,
            device VARCHAR(50) DEFAULT 'Unknown',
            browser VARCHAR(100) DEFAULT 'Unknown',
            os VARCHAR(100) DEFAULT 'Unknown',
            user_agent TEXT,
            page VARCHAR(500) DEFAULT '/',
            referrer VARCHAR(500) DEFAULT '',
            visited_at DATETIME DEFAULT CURRENT_TIMESTAMP,
            INDEX idx_ip (ip),
            INDEX idx_time (visited_at)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        require_once __DIR__ . '/marketing_tracking.php';
        ebMarketingEnsureSchema($pdo);
    } catch (PDOException $e) {
        resp(500, array('error' => 'DB error: ' . $e->getMessage()));
    }
    return $pdo;
}

function firebaseAdminAllowed() {
    $authorization = isset($_SERVER['HTTP_AUTHORIZATION']) ? $_SERVER['HTTP_AUTHORIZATION'] : (isset($_SERVER['REDIRECT_HTTP_AUTHORIZATION']) ? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] : '');
    if ($authorization === '' && function_exists('getallheaders')) {
        $headers = getallheaders();
        $authorization = is_array($headers) ? (string)($headers['Authorization'] ?? $headers['authorization'] ?? '') : '';
    }
    if (!preg_match('/^Bearer\s+(.+)$/i', $authorization, $match) || !function_exists('curl_init')) return false;
    $idToken = trim($match[1]);
    $handle = curl_init('https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=' . FIREBASE_WEB_API_KEY);
    curl_setopt_array($handle, array(
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST => true,
        CURLOPT_HTTPHEADER => array('Content-Type: application/json', 'Accept: application/json'),
        CURLOPT_POSTFIELDS => json_encode(array('idToken' => $idToken)),
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT => 8,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS
    ));
    $identityBody = curl_exec($handle);
    $identityStatus = (int)curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    curl_close($handle);
    $identity = is_string($identityBody) ? json_decode($identityBody, true) : null;
    $uid = is_array($identity) ? (string)($identity['users'][0]['localId'] ?? '') : '';
    if ($identityStatus < 200 || $identityStatus >= 300 || $uid === '') return false;

    $url = 'https://firestore.googleapis.com/v1/projects/' . FIREBASE_PROJECT_ID . '/databases/(default)/documents/users/' . rawurlencode($uid);
    $handle = curl_init($url);
    curl_setopt_array($handle, array(
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTPHEADER => array('Authorization: Bearer ' . $idToken, 'Accept: application/json'),
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT => 8,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS
    ));
    $profileBody = curl_exec($handle);
    $profileStatus = (int)curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    curl_close($handle);
    $profile = is_string($profileBody) ? json_decode($profileBody, true) : null;
    if ($profileStatus < 200 || $profileStatus >= 300 || !is_array($profile)) return false;
    $fields = $profile['fields'] ?? array();
    $role = $fields['role']['stringValue'] ?? '';
    $status = $fields['accountStatus']['stringValue'] ?? '';
    return $role === 'admin' && $status === 'active' ? $uid : false;
}

function auth() {
    $uid = firebaseAdminAllowed();
    if ($uid === false) {
        resp(401, array('error' => 'An active FSM administrator account is required.'));
    }
    $GLOBALS['ebMarketingAdminUid'] = $uid;
}

$action = isset($_GET['action']) ? $_GET['action'] : '';
$method = $_SERVER['REQUEST_METHOD'];
$allowedMethod = $action === 'google-connect' ? $method === 'POST' : $method === 'GET';
if (!$allowedMethod || !in_array($action, array('data', 'marketing', 'google-connect'), true)) {
    resp(404, array('error' => 'Unknown action'));
}

auth();

if ($action === 'google-connect' && $method === 'POST') {
    $result = ebGoogleCreateAuthorizationUrl(db(), (string)$GLOBALS['ebMarketingAdminUid']);
    if (($result['status'] ?? '') !== 'ready') resp(503, $result);
    resp(200, $result);
}

// DATA
if ($action === 'data' && $method === 'GET') {
    $d      = db();
    $limit  = min((int)(isset($_GET['limit'])  ? $_GET['limit']  : 100), 500);
    $offset = (int)(isset($_GET['offset']) ? $_GET['offset'] : 0);
    $from   = isset($_GET['from'])   ? $_GET['from']   : null;
    $to     = isset($_GET['to'])     ? $_GET['to']     : null;
    $search = isset($_GET['search']) ? $_GET['search'] : '';

    $stats = $d->query("SELECT
        COUNT(*) AS total_visits,
        COUNT(DISTINCT ip) AS unique_ips,
        COUNT(DISTINCT country_code) AS countries,
        SUM(DATE(visited_at) = CURDATE()) AS today,
        SUM(DATE(visited_at) >= DATE_SUB(CURDATE(), INTERVAL 7 DAY)) AS last_7d,
        SUM(DATE(visited_at) >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)) AS last_30d
        FROM visitor_logs")->fetch();

    $top_countries = $d->query("SELECT country, country_code, COUNT(*) AS visits
        FROM visitor_logs WHERE country != '' AND country != 'Unknown'
        GROUP BY country, country_code ORDER BY visits DESC LIMIT 10")->fetchAll();

    $top_pages = $d->query("SELECT page, COUNT(*) AS visits
        FROM visitor_logs GROUP BY page ORDER BY visits DESC LIMIT 10")->fetchAll();

    $devices = $d->query("SELECT device, COUNT(*) AS count
        FROM visitor_logs GROUP BY device ORDER BY count DESC")->fetchAll();

    $daily = $d->query("SELECT DATE(visited_at) AS date, COUNT(*) AS visits
        FROM visitor_logs WHERE visited_at >= DATE_SUB(NOW(), INTERVAL 30 DAY)
        GROUP BY DATE(visited_at) ORDER BY date ASC")->fetchAll();

    $hourly = $d->query("SELECT HOUR(visited_at) AS hour, COUNT(*) AS visits
        FROM visitor_logs WHERE DATE(visited_at) = CURDATE()
        GROUP BY HOUR(visited_at) ORDER BY hour ASC")->fetchAll();

    $where = array();
    $params = array();
    if ($from)   { $where[] = "visited_at >= ?"; $params[] = $from . ' 00:00:00'; }
    if ($to)     { $where[] = "visited_at <= ?"; $params[] = $to   . ' 23:59:59'; }
    if ($search) {
        $like = '%' . $search . '%';
        $where[] = "(ip LIKE ? OR country LIKE ? OR city LIKE ? OR browser LIKE ? OR page LIKE ? OR os LIKE ?)";
        $params[] = $like; $params[] = $like; $params[] = $like;
        $params[] = $like; $params[] = $like; $params[] = $like;
    }
    $wq = count($where) ? 'WHERE ' . implode(' AND ', $where) : '';

    $c = $d->prepare("SELECT COUNT(*) FROM visitor_logs $wq");
    $c->execute($params);
    $total = (int)$c->fetchColumn();

    $q = $d->prepare("SELECT id, ip, country, country_code, region, city, isp,
        device, browser, os, page, referrer, visited_at
        FROM visitor_logs $wq ORDER BY visited_at DESC LIMIT $limit OFFSET $offset");
    $q->execute($params);

    resp(200, array(
        'stats'         => $stats,
        'top_countries' => $top_countries,
        'top_pages'     => $top_pages,
        'devices'       => $devices,
        'daily'         => $daily,
        'hourly'        => $hourly,
        'logs'          => $q->fetchAll(),
        'total_rows'    => $total
    ));
}

// CONSENTED WEBSITE MARKETING SUMMARY (anonymous traffic and successful form deliveries)
if ($action === 'marketing' && $method === 'GET') {
    $d = db();
    $googleReporting = ebGoogleFetchReports($d);
    $dailyVisitors = $d->query("SELECT DATE(visited_at) AS day, COUNT(*) AS visits,
        COUNT(DISTINCT ip) AS visitors FROM visitor_logs
        WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 29 DAY)
        GROUP BY DATE(visited_at) ORDER BY day ASC")->fetchAll();
    $dailyEvents = $d->query("SELECT DATE(occurred_at) AS day,
        SUM(event_type IN ('contact_lead','service_lead')) AS leads,
        SUM(event_type IN ('phone_click','whatsapp_click','email_click','cta_click')) AS actions
        FROM marketing_events WHERE occurred_at >= DATE_SUB(CURDATE(), INTERVAL 29 DAY)
        GROUP BY DATE(occurred_at)")->fetchAll();

    $monthlyVisitors = $d->query("SELECT DATE_FORMAT(visited_at, '%Y-%m') AS month,
        COUNT(*) AS visits, COUNT(DISTINCT ip) AS visitors FROM visitor_logs
        WHERE ip LIKE 'anon:%' AND visited_at >= DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 11 MONTH), '%Y-%m-01')
        GROUP BY DATE_FORMAT(visited_at, '%Y-%m') ORDER BY month ASC")->fetchAll();
    $monthlyEvents = $d->query("SELECT DATE_FORMAT(occurred_at, '%Y-%m') AS month,
        SUM(event_type IN ('contact_lead','service_lead')) AS leads,
        SUM(event_type IN ('phone_click','whatsapp_click','email_click','cta_click')) AS actions
        FROM marketing_events WHERE occurred_at >= DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 11 MONTH), '%Y-%m-01')
        GROUP BY DATE_FORMAT(occurred_at, '%Y-%m')")->fetchAll();

    $overview = array();
    foreach (array('today' => 'CURDATE()', 'month' => "DATE_FORMAT(CURDATE(), '%Y-%m-01')",
                   'previous_month' => "DATE_FORMAT(DATE_SUB(CURDATE(), INTERVAL 1 MONTH), '%Y-%m-01')") as $key => $startExpr) {
        $endExpr = $key === 'today' ? 'DATE_ADD(CURDATE(), INTERVAL 1 DAY)' :
            ($key === 'previous_month' ? "DATE_FORMAT(CURDATE(), '%Y-%m-01')" : 'DATE_ADD(CURDATE(), INTERVAL 1 DAY)');
        $q = $d->query("SELECT COUNT(*) AS visits, COUNT(DISTINCT ip) AS visitors
            FROM visitor_logs WHERE ip LIKE 'anon:%' AND visited_at >= $startExpr AND visited_at < $endExpr")->fetch();
        $e = $d->query("SELECT SUM(event_type IN ('contact_lead','service_lead')) AS leads,
            SUM(event_type IN ('phone_click','whatsapp_click','email_click','cta_click')) AS actions
            FROM marketing_events WHERE occurred_at >= $startExpr AND occurred_at < $endExpr")->fetch();
        $overview[$key] = array_merge($q ?: array(), $e ?: array());
    }

    $sourceRows = $d->query("SELECT
        CASE
          WHEN utm_source <> '' THEN utm_source
          WHEN referrer = '' THEN 'Direct'
          ELSE referrer
        END AS source,
        CASE
          WHEN utm_medium <> '' THEN utm_medium
          WHEN referrer = '' THEN 'direct'
          WHEN referrer LIKE '%google.%' OR referrer LIKE '%bing.%' THEN 'organic'
          WHEN referrer LIKE '%facebook.%' OR referrer LIKE '%instagram.%' OR referrer LIKE '%linkedin.%' OR referrer LIKE '%youtube.%' THEN 'social'
          ELSE 'referral'
        END AS medium,
        COALESCE(NULLIF(utm_campaign, ''), '—') AS campaign,
        COUNT(*) AS visits, COUNT(DISTINCT ip) AS visitors
        FROM visitor_logs WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
        GROUP BY source, medium, campaign ORDER BY visits DESC LIMIT 30")->fetchAll();
    $sourceEvents = $d->query("SELECT
        CASE WHEN utm_source <> '' THEN utm_source WHEN referrer = '' THEN 'Direct' ELSE referrer END AS source,
        CASE WHEN utm_medium <> '' THEN utm_medium
          WHEN referrer = '' THEN 'direct'
          WHEN referrer LIKE '%google.%' OR referrer LIKE '%bing.%' THEN 'organic'
          WHEN referrer LIKE '%facebook.%' OR referrer LIKE '%instagram.%' OR referrer LIKE '%linkedin.%' OR referrer LIKE '%youtube.%' THEN 'social'
          ELSE 'referral' END AS medium,
        COALESCE(NULLIF(utm_campaign, ''), '—') AS campaign,
        SUM(event_type IN ('contact_lead','service_lead')) AS leads,
        SUM(event_type IN ('phone_click','whatsapp_click','email_click','cta_click')) AS actions
        FROM marketing_events WHERE occurred_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
        GROUP BY source, medium, campaign")->fetchAll();
    $sourceKey = function ($row) { return strtolower($row['source'] . "\n" . $row['medium'] . "\n" . $row['campaign']); };
    $sources = array();
    foreach ($sourceRows as $row) {
        $row['leads'] = 0; $row['actions'] = 0;
        $sources[$sourceKey($row)] = $row;
    }
    foreach ($sourceEvents as $row) {
        $key = $sourceKey($row);
        if (!isset($sources[$key])) $sources[$key] = array_merge($row, array('visits' => 0, 'visitors' => 0));
        $sources[$key]['leads'] = (int)$row['leads'];
        $sources[$key]['actions'] = (int)$row['actions'];
    }
    usort($sources, function ($a, $b) { return (int)$b['visits'] <=> (int)$a['visits']; });

    $landing = $d->query("SELECT page, COUNT(*) AS visits, COUNT(DISTINCT ip) AS visitors
        FROM visitor_logs WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
        GROUP BY page ORDER BY visits DESC LIMIT 12")->fetchAll();
    $landingEvents = $d->query("SELECT page,
        SUM(event_type IN ('contact_lead','service_lead')) AS leads,
        SUM(event_type IN ('phone_click','whatsapp_click','email_click','cta_click')) AS actions
        FROM marketing_events WHERE occurred_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
        GROUP BY page")->fetchAll();
    $landingMap = array();
    foreach ($landingEvents as $event) $landingMap[$event['page']] = $event;
    foreach ($landing as &$pageRow) {
        $pageRow['leads'] = isset($landingMap[$pageRow['page']]) ? (int)$landingMap[$pageRow['page']]['leads'] : 0;
        $pageRow['actions'] = isset($landingMap[$pageRow['page']]) ? (int)$landingMap[$pageRow['page']]['actions'] : 0;
    }
    unset($pageRow);

    $dailyMap = array();
    foreach ($dailyVisitors as $row) $dailyMap[$row['day']] = array_merge($row, array('leads' => 0, 'actions' => 0));
    foreach ($dailyEvents as $row) {
        if (!isset($dailyMap[$row['day']])) $dailyMap[$row['day']] = array('day' => $row['day'], 'visits' => 0, 'visitors' => 0);
        $dailyMap[$row['day']]['leads'] = (int)$row['leads']; $dailyMap[$row['day']]['actions'] = (int)$row['actions'];
    }
    ksort($dailyMap);
    $monthlyMap = array();
    foreach ($monthlyVisitors as $row) $monthlyMap[$row['month']] = array_merge($row, array('leads' => 0, 'actions' => 0));
    foreach ($monthlyEvents as $row) {
        if (!isset($monthlyMap[$row['month']])) $monthlyMap[$row['month']] = array('month' => $row['month'], 'visits' => 0, 'visitors' => 0);
        $monthlyMap[$row['month']]['leads'] = (int)$row['leads']; $monthlyMap[$row['month']]['actions'] = (int)$row['actions'];
    }
    ksort($monthlyMap);

    $eventCounts = $d->query("SELECT event_type, COUNT(*) AS total FROM marketing_events
        WHERE occurred_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY) GROUP BY event_type ORDER BY total DESC")->fetchAll();
    $geoSummary = $d->query("SELECT
        COALESCE(SUM(LOWER(city) LIKE '%jaipur%'), 0) AS jaipurVisits,
        COALESCE(SUM(LOWER(region) LIKE '%rajasthan%'), 0) AS rajasthanVisits,
        COALESCE(SUM(city <> '' AND city <> 'Unknown'), 0) AS locationTaggedVisits
        FROM visitor_logs WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)")->fetch();
    $topCities = $d->query("SELECT city, region, COUNT(*) AS visits FROM visitor_logs
        WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
          AND city <> '' AND city <> 'Unknown'
        GROUP BY city, region ORDER BY visits DESC LIMIT 12")->fetchAll();
    $aiReferralVisits = (int)$d->query("SELECT COUNT(*) FROM visitor_logs
        WHERE ip LIKE 'anon:%' AND visited_at >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
          AND (LOWER(referrer) LIKE '%chatgpt.%' OR LOWER(referrer) LIKE '%perplexity.%'
            OR LOWER(referrer) LIKE '%gemini.%' OR LOWER(referrer) LIKE '%copilot.%'
            OR LOWER(referrer) LIKE '%claude.%' OR LOWER(referrer) LIKE '%you.com%')")->fetchColumn();
    $lastConsentPageView = $d->query("SELECT MAX(visited_at) FROM visitor_logs WHERE ip LIKE 'anon:%'")->fetchColumn();
    $lastMarketingEvent = $d->query("SELECT MAX(occurred_at) FROM marketing_events")->fetchColumn();
    resp(200, array(
        'overview' => $overview,
        'daily' => array_values($dailyMap),
        'monthly' => array_values($monthlyMap),
        'sources' => array_slice(array_values($sources), 0, 20),
        'landing_pages' => $landing,
        'event_counts' => $eventCounts,
        'geo' => array_merge($geoSummary ?: array('jaipurVisits' => 0, 'rajasthanVisits' => 0), array('topCities' => $topCities)),
        'aiReferralVisits' => $aiReferralVisits,
        'lastConsentPageView' => $lastConsentPageView ?: null,
        'lastMarketingEvent' => $lastMarketingEvent ?: null,
        'googleReporting' => $googleReporting,
        'tracking_note' => 'Reach and actions include only anonymous first-party analytics rows created after visitors allow analytics cookies. Successful contact and service form leads are recorded after email delivery succeeds.'
    ));
}

resp(404, array('error' => 'Unknown action'));
