<?php
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/google_reporting.php';

header('Cache-Control: no-store, max-age=0');
header('Referrer-Policy: no-referrer');

$redirect = 'https://echelbee.in/fsm-portal/';
$finish = function ($result) use ($redirect) {
    header('Location: ' . $redirect . '?googleReports=' . rawurlencode($result), true, 303);
    exit;
};

$state = isset($_GET['state']) ? trim((string)$_GET['state']) : '';
$code = isset($_GET['code']) ? trim((string)$_GET['code']) : '';
if ($state === '' || strlen($state) > 256 || $code === '' || strlen($code) > 4096 || isset($_GET['error'])) {
    $finish('cancelled');
}

try {
    $pdo = getDB();
    if (ebGoogleCompleteAuthorization($pdo, $state, $code)) $finish('connected');
} catch (Throwable $e) {
    error_log('Google reporting connection could not be completed.');
}
$finish('error');
