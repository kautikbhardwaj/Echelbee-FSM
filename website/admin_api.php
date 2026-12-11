<?php
require_once __DIR__ . '/config.php';
define('ADMIN_USER', ADMIN_USERNAME !== '' ? ADMIN_USERNAME : 'echelbee');
define('SUPPORT_MAIL', SUPPORT_EMAIL);
define('FROM_MAIL', FROM_EMAIL);
define('FIREBASE_PROJECT_ID', 'ech-el-bee-fsm');
define('FIREBASE_WEB_API_KEY', 'AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I');

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
header('Pragma: no-cache');
header('Expires: 0');
header('Surrogate-Control: no-store');
header('Vary: Origin');
$requestOrigin = isset($_SERVER['HTTP_ORIGIN']) ? $_SERVER['HTTP_ORIGIN'] : '';
$allowedOrigins = array('https://echelbee.in', 'https://www.echelbee.in', 'http://localhost:8080', 'http://127.0.0.1:8080');
if (in_array($requestOrigin, $allowedOrigins, true)) {
    header('Access-Control-Allow-Origin: ' . $requestOrigin);
}
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, X-Admin-Token, Authorization');
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}

function resp($code, $data) {
    http_response_code($code);
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function getBody() {
    return json_decode(file_get_contents('php://input'), true) ?: array();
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
        $pdo->exec("CREATE TABLE IF NOT EXISTS admin_sessions (
            token VARCHAR(64) PRIMARY KEY,
            expires_at DATETIME NOT NULL,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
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
        $pdo->exec("CREATE TABLE IF NOT EXISTS admin_credentials (
            id TINYINT UNSIGNED NOT NULL PRIMARY KEY,
            username VARCHAR(64) NOT NULL,
            password_hash VARCHAR(255) NOT NULL,
            updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        $pdo->exec("CREATE TABLE IF NOT EXISTS admin_password_resets (
            id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
            token_hash CHAR(64) NOT NULL UNIQUE,
            request_ip_hash CHAR(64) NOT NULL,
            expires_at DATETIME NOT NULL,
            used_at DATETIME DEFAULT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            INDEX idx_reset_ip_created (request_ip_hash, created_at),
            INDEX idx_reset_expiry (expires_at)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    } catch (PDOException $e) {
        resp(500, array('error' => 'DB error: ' . $e->getMessage()));
    }
    return $pdo;
}

function sendAdminEmail($subject, $html) {
    $wpLoad = __DIR__ . '/wp-load.php';
    if (is_file($wpLoad)) require_once $wpLoad;

    $headers = array(
        'MIME-Version: 1.0',
        'Content-Type: text/html; charset=UTF-8',
        'From: Ech El Bee <' . FROM_MAIL . '>'
    );
    if (function_exists('wp_mail')) {
        return wp_mail(SUPPORT_MAIL, $subject, $html, $headers);
    }
    return @mail(SUPPORT_MAIL, $subject, $html, implode("\r\n", $headers));
}

function makeToken() {
    $token = bin2hex(random_bytes(32));
    $exp = date('Y-m-d H:i:s', strtotime('+12 hours'));
    $d = db();
    $d->exec("DELETE FROM admin_sessions WHERE expires_at < NOW()");
    $d->prepare("INSERT INTO admin_sessions (token, expires_at) VALUES (?, ?)")->execute(array($token, $exp));
    return $token;
}

function checkToken($token) {
    if (!$token) return false;
    $s = db()->prepare("SELECT token FROM admin_sessions WHERE token = ? AND expires_at > NOW()");
    $s->execute(array($token));
    return (bool)$s->fetch();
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
    return $role === 'admin' && $status === 'active';
}

function auth($allowFirebaseAdmin = false) {
    $token = isset($_SERVER['HTTP_X_ADMIN_TOKEN']) ? $_SERVER['HTTP_X_ADMIN_TOKEN'] : '';
    if (!$token) $token = isset($_GET['token']) ? $_GET['token'] : '';
    if (checkToken($token)) return;
    if ($allowFirebaseAdmin && firebaseAdminAllowed()) return;
    resp(401, array('error' => 'Invalid or expired session'));
}

$action = isset($_GET['action']) ? $_GET['action'] : '';
$method = $_SERVER['REQUEST_METHOD'];

// LOGIN
if ($action === 'login' && $method === 'POST') {
    $b = getBody();
    $user = strtolower(trim(isset($b['username']) ? $b['username'] : ''));
    $pass = isset($b['password']) ? (string)$b['password'] : '';
    $credential = db()->query("SELECT username, password_hash FROM admin_credentials WHERE id = 1 LIMIT 1")->fetch();
    if ($user !== ADMIN_USER || !$credential || !password_verify($pass, $credential['password_hash'])) {
        usleep(400000);
        resp(401, array('error' => 'Invalid username or password'));
    }
    try {
        $token = makeToken();
        resp(200, array('token' => $token, 'expires_in' => 43200));
    } catch (Exception $e) {
        resp(500, array('error' => 'Session error: ' . $e->getMessage()));
    }
}

// FORGOT PASSWORD: issue a short-lived, single-use link to the fixed support inbox.
if ($action === 'forgot' && $method === 'POST') {
    $d = db();
    $ip = isset($_SERVER['REMOTE_ADDR']) ? $_SERVER['REMOTE_ADDR'] : 'unknown';
    $ipHash = hash('sha256', $ip);
    $rate = $d->prepare("SELECT COUNT(*) FROM admin_password_resets WHERE request_ip_hash = ? AND created_at >= DATE_SUB(NOW(), INTERVAL 1 HOUR)");
    $rate->execute(array($ipHash));
    $ipRequests = (int)$rate->fetchColumn();
    $globalRequests = (int)$d->query("SELECT COUNT(*) FROM admin_password_resets WHERE created_at >= DATE_SUB(NOW(), INTERVAL 1 HOUR)")->fetchColumn();
    if ($ipRequests >= 3 || $globalRequests >= 10) {
        resp(429, array('ok' => false, 'message' => 'Too many reset requests. Please wait before trying again.'));
    }

    $d->exec("DELETE FROM admin_password_resets WHERE created_at < DATE_SUB(NOW(), INTERVAL 14 DAY)");
    $token = bin2hex(random_bytes(32));
    $tokenHash = hash('sha256', $token);
    $insert = $d->prepare("INSERT INTO admin_password_resets (token_hash, request_ip_hash, expires_at) VALUES (?, ?, DATE_ADD(NOW(), INTERVAL 30 MINUTE))");
    $insert->execute(array($tokenHash, $ipHash));

    $resetUrl = 'https://www.echelbee.in/admin.html?reset=' . rawurlencode($token);
    $safeUrl = htmlspecialchars($resetUrl, ENT_QUOTES, 'UTF-8');
    $subject = 'Ech El Bee Admin — Password reset link';
    $html  = '<html><body style="font-family:Arial,sans-serif;background:#f5f7fa;padding:20px">';
    $html .= '<div style="max-width:520px;margin:0 auto;background:#fff;border-radius:10px;overflow:hidden">';
    $html .= '<div style="background:#0066FF;padding:24px;text-align:center"><h2 style="color:#fff;margin:0">Ech El Bee Admin</h2></div>';
    $html .= '<div style="padding:28px;color:#253247"><p>A password reset was requested for the admin page.</p>';
    $html .= '<p><a href="' . $safeUrl . '" style="display:inline-block;background:#0066FF;color:#fff;padding:12px 20px;border-radius:6px;text-decoration:none">Set a new password</a></p>';
    $html .= '<p>This one-time link expires in 30 minutes. If you did not request it, ignore this email. No password is included in this message.</p>';
    $html .= '<p style="font-size:12px;color:#667085">If the button does not open, copy this address:<br><a href="' . $safeUrl . '">' . $safeUrl . '</a></p></div>';
    $html .= '<div style="background:#0A1929;padding:12px;text-align:center;font-size:11px;color:#aaa">Ech El Bee · Jaipur</div>';
    $html .= '</div></body></html>';
    $sent = sendAdminEmail($subject, $html);
    if (!$sent) {
        $d->prepare("DELETE FROM admin_password_resets WHERE token_hash = ?")->execute(array($tokenHash));
        resp(502, array('ok' => false, 'message' => 'The reset email could not be sent. Please check the website email service.'));
    }
    resp(200, array('ok' => true, 'message' => 'A one-time reset link was sent to ' . SUPPORT_MAIL . '. It expires in 30 minutes.'));
}

// SET PASSWORD FROM A VALID, SINGLE-USE RESET LINK.
if ($action === 'reset' && $method === 'POST') {
    $b = getBody();
    $token = isset($b['token']) ? (string)$b['token'] : '';
    $password = isset($b['password']) ? (string)$b['password'] : '';
    if (!preg_match('/\A[a-f0-9]{64}\z/i', $token)) {
        resp(400, array('ok' => false, 'message' => 'This reset link is invalid or expired. Request a new one.'));
    }
    if (strlen($password) < 10 || !preg_match('/[A-Z]/', $password) || !preg_match('/[a-z]/', $password) || !preg_match('/[0-9]/', $password) || !preg_match('/[^a-zA-Z0-9]/', $password)) {
        resp(400, array('ok' => false, 'message' => 'Use at least 10 characters with uppercase, lowercase, a number, and a symbol.'));
    }

    $d = db();
    try {
        $d->beginTransaction();
        $tokenQuery = $d->prepare("SELECT id FROM admin_password_resets WHERE token_hash = ? AND used_at IS NULL AND expires_at > NOW() LIMIT 1 FOR UPDATE");
        $tokenQuery->execute(array(hash('sha256', $token)));
        if (!$tokenQuery->fetch()) {
            $d->rollBack();
            resp(400, array('ok' => false, 'message' => 'This reset link is invalid or expired. Request a new one.'));
        }
        $passwordHash = password_hash($password, PASSWORD_DEFAULT);
        $save = $d->prepare("INSERT INTO admin_credentials (id, username, password_hash, updated_at) VALUES (1, ?, ?, NOW()) ON DUPLICATE KEY UPDATE username = VALUES(username), password_hash = VALUES(password_hash), updated_at = NOW()");
        $save->execute(array(ADMIN_USER, $passwordHash));
        $d->exec("UPDATE admin_password_resets SET used_at = NOW() WHERE used_at IS NULL");
        $d->exec("DELETE FROM admin_sessions");
        $d->commit();
        resp(200, array('ok' => true, 'message' => 'Admin password updated. Sign in with the new password.'));
    } catch (Throwable $e) {
        if ($d->inTransaction()) $d->rollBack();
        resp(500, array('ok' => false, 'message' => 'The password could not be updated. Please request a new reset link.'));
    }
}

// LOGOUT
if ($action === 'logout' && $method === 'POST') {
    $token = isset($_SERVER['HTTP_X_ADMIN_TOKEN']) ? $_SERVER['HTTP_X_ADMIN_TOKEN'] : '';
    if ($token) db()->prepare("DELETE FROM admin_sessions WHERE token = ?")->execute(array($token));
    resp(200, array('ok' => true));
}

// All routes below need a valid token
auth($action === 'marketing');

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
    $lastConsentPageView = $d->query("SELECT MAX(visited_at) FROM visitor_logs WHERE ip LIKE 'anon:%'")->fetchColumn();
    $lastMarketingEvent = $d->query("SELECT MAX(occurred_at) FROM marketing_events")->fetchColumn();
    if ($lastConsentPageView === false) $lastConsentPageView = null;
    if ($lastMarketingEvent === false) $lastMarketingEvent = null;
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
    resp(200, array(
        'overview' => $overview,
        'daily' => array_values($dailyMap),
        'monthly' => array_values($monthlyMap),
        'sources' => array_slice(array_values($sources), 0, 20),
        'landing_pages' => $landing,
        'event_counts' => $eventCounts,
        'lastConsentPageView' => $lastConsentPageView,
        'lastMarketingEvent' => $lastMarketingEvent,
        'generatedAt' => gmdate('c'),
        'geo' => array_merge($geoSummary ?: array('jaipurVisits' => 0, 'rajasthanVisits' => 0), array('topCities' => $topCities)),
        'aiReferralVisits' => $aiReferralVisits,
        'tracking_note' => 'Reach and actions include only anonymous first-party analytics rows created after visitors allow analytics cookies. Successful contact and service form leads are recorded after email delivery succeeds.'
    ));
}

// PURGE
if ($action === 'purge' && $method === 'POST') {
    db()->exec("TRUNCATE TABLE visitor_logs");
    resp(200, array('ok' => true));
}

// DELETE single row
if ($action === 'delete' && $method === 'POST') {
    $b  = getBody();
    $id = (int)(isset($b['id']) ? $b['id'] : 0);
    if (!$id) resp(400, array('error' => 'ID required'));
    db()->prepare("DELETE FROM visitor_logs WHERE id = ?")->execute(array($id));
    resp(200, array('ok' => true));
}

resp(404, array('error' => 'Unknown action'));
