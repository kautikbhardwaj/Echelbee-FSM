<?php
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, max-age=0');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}
if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    header('Allow: POST, OPTIONS');
    exit;
}

// Accept requests only from the public site. The endpoint has no CORS access.
$allowedHosts = array('echelbee.in', 'www.echelbee.in');
$origin = isset($_SERVER['HTTP_ORIGIN']) ? parse_url($_SERVER['HTTP_ORIGIN'], PHP_URL_HOST) : '';
$fetchSite = isset($_SERVER['HTTP_SEC_FETCH_SITE']) ? strtolower($_SERVER['HTTP_SEC_FETCH_SITE']) : '';
if (($origin && !in_array(strtolower($origin), $allowedHosts, true)) || $fetchSite === 'cross-site') {
    http_response_code(403);
    echo json_encode(array('ok' => false));
    exit;
}

// Enforce CookieAdmin analytics consent server-side as well as in the browser.
$cookieValue = isset($_COOKIE['cookieadmin_consent']) ? $_COOKIE['cookieadmin_consent'] : '';
$consent = is_string($cookieValue) ? json_decode($cookieValue, true) : null;
$analyticsAllowed = is_array($consent)
    && (!isset($consent['reject']) || (string)$consent['reject'] !== 'true')
    && ((isset($consent['accept']) && (string)$consent['accept'] === 'true')
        || (isset($consent['analytics']) && (string)$consent['analytics'] === 'true'));
if (!$analyticsAllowed) {
    http_response_code(204);
    exit;
}

$contentLength = isset($_SERVER['CONTENT_LENGTH']) ? (int)$_SERVER['CONTENT_LENGTH'] : 0;
if ($contentLength > 4096) {
    http_response_code(413);
    echo json_encode(array('ok' => false));
    exit;
}
$body = json_decode(file_get_contents('php://input'), true);
if (!is_array($body)) {
    http_response_code(400);
    echo json_encode(array('ok' => false));
    exit;
}

$visitorId = isset($body['visitorId']) ? strtolower(trim((string)$body['visitorId'])) : '';
if (!preg_match('/^[a-f0-9-]{36}$/', $visitorId)) {
    http_response_code(400);
    echo json_encode(array('ok' => false));
    exit;
}

// Keep only the page path and referrer host; discard query strings and fragments.
$pageUrl = isset($body['page']) ? (string)$body['page'] : '/';
$pageParts = parse_url($pageUrl);
$page = isset($pageParts['path']) ? $pageParts['path'] : '/';
$page = '/' . ltrim(substr($page, 0, 490), '/');
$referrerHost = '';
if (!empty($body['referrer'])) {
    $referrerHost = parse_url((string)$body['referrer'], PHP_URL_HOST);
    if (!is_string($referrerHost) || preg_match('/[^a-z0-9.-]/i', $referrerHost)) {
        $referrerHost = '';
    }
    if (in_array(strtolower($referrerHost), $allowedHosts, true)) {
        $referrerHost = '';
    }
    $referrerHost = substr($referrerHost, 0, 250);
}
$ua = isset($_SERVER['HTTP_USER_AGENT']) ? substr((string)$_SERVER['HTTP_USER_AGENT'], 0, 500) : '';

function ebTrackDevice($ua) {
    if (preg_match('/iPad|Tablet|PlayBook/i', $ua)) return 'Tablet';
    if (preg_match('/Mobile|Android|iPhone|iPod|Windows Phone/i', $ua)) return 'Mobile';
    return 'Desktop';
}
function ebTrackBrowser($ua) {
    if (preg_match('/Edg\//i', $ua)) return 'Edge';
    if (preg_match('/OPR\//i', $ua)) return 'Opera';
    if (preg_match('/SamsungBrowser/i', $ua)) return 'Samsung';
    if (preg_match('/Chrome\//i', $ua)) return 'Chrome';
    if (preg_match('/Firefox\//i', $ua)) return 'Firefox';
    if (preg_match('/Safari/i', $ua)) return 'Safari';
    return 'Other';
}
function ebTrackOS($ua) {
    if (preg_match('/Windows/i', $ua)) return 'Windows';
    if (preg_match('/iPhone|iPad/i', $ua)) return 'iOS';
    if (preg_match('/Android/i', $ua)) return 'Android';
    if (preg_match('/Mac OS X/i', $ua)) return 'macOS';
    if (preg_match('/Linux/i', $ua)) return 'Linux';
    return 'Unknown';
}

require_once __DIR__ . '/config.php';
require_once __DIR__ . '/marketing_tracking.php';
try {
    $pdo = getDB();
    ebMarketingEnsureSchema($pdo);
    $attribution = ebMarketingAttribution($body);
    $eventType = isset($body['eventType']) ? trim((string)$body['eventType']) : '';
    if ($eventType !== '') {
        $ok = ebMarketingRecordEvent($pdo, $visitorId, $eventType, $pageUrl, $referrerHost, $attribution);
        if (!$ok) {
            http_response_code(400);
            echo json_encode(array('ok' => false));
            exit;
        }
        echo json_encode(array('ok' => true));
        exit;
    }
    // The existing IP column stores a consented, random first-party visitor ID.
    // No raw IP, precise location, ISP, or full user-agent is persisted.
    $stmt = $pdo->prepare("INSERT INTO visitor_logs
        (ip, country, country_code, region, city, isp, lat, lon, device, browser, os, user_agent, page, referrer,
         utm_source, utm_medium, utm_campaign, utm_content, utm_term)
        VALUES (?, '', '', '', '', '', NULL, NULL, ?, ?, ?, '', ?, ?, ?, ?, ?, ?, ?)");
    $stmt->execute(array(
        'anon:' . $visitorId,
        ebTrackDevice($ua),
        ebTrackBrowser($ua),
        ebTrackOS($ua),
        $page,
        $referrerHost,
        $attribution['utm_source'],
        $attribution['utm_medium'],
        $attribution['utm_campaign'],
        $attribution['utm_content'],
        $attribution['utm_term']
    ));
    echo json_encode(array('ok' => true));
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(array('ok' => false, 'error' => 'tracking_unavailable'));
}
