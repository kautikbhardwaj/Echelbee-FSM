<?php
declare(strict_types=1);

// Keep WordPress theme/plugin output and shutdown hooks out of this API.
// The outer buffer remains until PHP finishes so late HTML cannot corrupt JSON.
$GLOBALS['fsmAlertJsonResponse'] = '{"sent":false}';
ob_start(static function (string $output): string {
    return $GLOBALS['fsmAlertJsonResponse'];
}, 0, PHP_OUTPUT_HANDLER_CLEANABLE);
if (!defined('WP_USE_THEMES')) define('WP_USE_THEMES', false);
if (!defined('DOING_AJAX')) define('DOING_AJAX', true);

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');

function reply(int $status, bool $sent): void {
    http_response_code($status);
    $GLOBALS['fsmAlertJsonResponse'] = json_encode(['sent' => $sent]);
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') reply(405, false);
$raw = file_get_contents('php://input', false, null, 0, 8193);
if ($raw === false || strlen($raw) > 8192) reply(413, false);
$input = json_decode($raw, true);
if (!is_array($input)) reply(400, false);
$token = $input['idToken'] ?? null;
$uid = $input['uid'] ?? null;
$actorUid = $input['actorUid'] ?? $uid;
$type = $input['alertType'] ?? null;
$alertId = $input['alertId'] ?? null;
$count = $input['denialCount'] ?? null;
$failureThreshold = $input['failureThreshold'] ?? 3;
$failedAttemptsInput = $input['failedAttempts'] ?? [];
$allowed = [
    'location_permission_denied', 'calls_permission_denied',
    'location_services_off', 'location_not_updated', 'mobile_data_off',
];
$worker = isset($_SERVER['HTTP_X_FSM_SIGNATURE']);
if ((!$worker && (!is_string($token) || strlen($token) < 100 || strlen($token) > 4096)) ||
    !is_string($uid) || !preg_match('/^[A-Za-z0-9_-]{8,128}$/', $uid) ||
    !is_string($actorUid) || !preg_match('/^[A-Za-z0-9_-]{8,128}$/', $actorUid) ||
    !is_string($type) || !in_array($type, $allowed, true) ||
    !is_string($alertId) ||
    !str_starts_with($alertId, $uid . '_' . $type . '_') ||
    !preg_match('/^\d{4}-\d{2}-\d{2}(?:_[A-Za-z0-9_-]{1,80})?$/', substr($alertId, strlen($uid . '_' . $type . '_'))) ||
    !is_int($count) || $count < 1 || $count > 100000 ||
    !is_int($failureThreshold) || $failureThreshold < 1 || $failureThreshold > 10 ||
    !is_array($failedAttemptsInput) || count($failedAttemptsInput) > 10) {
    reply(400, false);
}
$alertDate = substr(substr($alertId, strlen($uid . '_' . $type . '_')), 0, 10);
$alertTimestamp = strtotime($alertDate . ' 00:00:00 UTC');
if ($alertTimestamp === false || gmdate('Y-m-d', $alertTimestamp) !== $alertDate ||
    $alertTimestamp < time() - 31 * 86400 || $alertTimestamp > time() + 86400) {
    reply(400, false);
}

$wpLoad = __DIR__ . '/../../wp-load.php';
if (!is_readable($wpLoad)) reply(503, false);
require_once $wpLoad;

if ($worker) {
    $secret = defined('FSM_ALERT_WEBHOOK_SECRET') ? FSM_ALERT_WEBHOOK_SECRET : getenv('FSM_ALERT_WEBHOOK_SECRET');
    if (!$secret) {
        $runtimePath = dirname(__DIR__, 3) . '/fsm-backend/private/runtime.json';
        if (is_readable($runtimePath)) {
            $runtime = json_decode(file_get_contents($runtimePath), true);
            $secret = $runtime['mailSecret'] ?? null;
        }
    }
    $when = $_SERVER['HTTP_X_FSM_TIME'] ?? '';
    if (!is_string($secret) || strlen($secret) < 32 || !ctype_digit($when) ||
        abs(time() - (int)$when) > 300 ||
        !hash_equals(hash_hmac('sha256', $when . '.' . $raw, $secret), $_SERVER['HTTP_X_FSM_SIGNATURE'])) reply(403, false);
} else {
$response = wp_remote_post(
    'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I',
    [
        'timeout' => 12,
        'headers' => ['Content-Type' => 'application/json'],
        'body' => wp_json_encode(['idToken' => $token]),
    ]
);
if (is_wp_error($response) || wp_remote_retrieve_response_code($response) !== 200) reply(401, false);
$account = json_decode(wp_remote_retrieve_body($response), true);
if (($account['users'][0]['localId'] ?? null) !== $actorUid) reply(403, false);

// Employee devices may report their own alerts. Admin web sessions may report
// a target employee's silent phone response after a fetch timeout; verify the
// admin role through the same Firestore rules that protect the portal.
if ($actorUid !== $uid) {
    $profileUrl = 'https://firestore.googleapis.com/v1/projects/ech-el-bee-fsm/databases/(default)/documents/users/' . rawurlencode($actorUid);
    $profileResponse = wp_remote_get($profileUrl, [
        'timeout' => 12,
        'headers' => ['Authorization' => 'Bearer ' . $token],
    ]);
    if (is_wp_error($profileResponse) || wp_remote_retrieve_response_code($profileResponse) !== 200) reply(403, false);
    $profile = json_decode(wp_remote_retrieve_body($profileResponse), true);
    $role = $profile['fields']['role']['stringValue'] ?? null;
    $status = $profile['fields']['accountStatus']['stringValue'] ?? null;
    if ($role !== 'admin' || $status !== 'active') reply(403, false);
}

    // Verify the incident itself using the caller's Firestore permissions.
    $url = 'https://firestore.googleapis.com/v1/projects/ech-el-bee-fsm/databases/(default)/documents/supportAlerts/' . rawurlencode($alertId);
    $incident = wp_remote_get($url, ['timeout'=>10, 'headers'=>['Authorization'=>'Bearer '.$token]]);
    if (is_wp_error($incident) || wp_remote_retrieve_response_code($incident) !== 200) reply(403, false);
    $fields = json_decode(wp_remote_retrieve_body($incident), true)['fields'] ?? [];
    if (($fields['userId']['stringValue'] ?? '') !== $uid || ($fields['alertType']['stringValue'] ?? '') !== $type) reply(403, false);
}
$key = 'fsm_support_mail_' . hash('sha256', $alertId);
if (get_option($key, false) !== false) reply(200, true);
global $wpdb;
$lockKey = substr($key, 0, 64);
if ((int)$wpdb->get_var($wpdb->prepare('SELECT GET_LOCK(%s, 5)', $lockKey)) !== 1) reply(503, false);
register_shutdown_function(static function () use ($wpdb, $lockKey) {
    $wpdb->get_var($wpdb->prepare('SELECT RELEASE_LOCK(%s)', $lockKey));
});
wp_cache_delete($key, 'options');
if (get_option($key, false) !== false) reply(200, true);

$name = sanitize_text_field((string) ($input['employeeName'] ?? 'Employee'));
$employeeId = sanitize_text_field((string) ($input['employeeId'] ?? 'Not recorded'));
$message = sanitize_textarea_field((string) ($input['message'] ?? 'Monitoring access unavailable.'));
$occurredAt = sanitize_text_field((string) ($input['occurredAt'] ?? ''));
$timestampPattern = '/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [A-Za-z0-9+:-]{1,16}$/';
if (!preg_match($timestampPattern, $occurredAt)) $occurredAt = gmdate('Y-m-d H:i:s') . ' UTC';
$name = mb_substr($name, 0, 120);
$employeeId = mb_substr($employeeId, 0, 80);
$message = mb_substr($message, 0, 500);
$attemptLines = [];
foreach ($failedAttemptsInput as $attempt) {
    if (!is_array($attempt)) continue;
    $gps = array_key_exists('locationServicesEnabled', $attempt) && is_bool($attempt['locationServicesEnabled'])
        ? ($attempt['locationServicesEnabled'] ? 'on' : 'off') : 'unknown';
    $data = array_key_exists('mobileDataEnabled', $attempt) && is_bool($attempt['mobileDataEnabled'])
        ? ($attempt['mobileDataEnabled'] ? 'on' : 'off') : 'unknown';
    $attemptLines[] = sprintf(
        '#%s at %s · GPS %s · mobile data %s · %s',
        sanitize_text_field((string) ($attempt['attemptNumber'] ?? '?')),
        sanitize_text_field((string) ($attempt['eventAt'] ?? 'time unavailable')),
        $gps,
        $data,
        sanitize_text_field((string) ($attempt['failureReason'] ?? 'no response'))
    );
}
$attemptDetails = $attemptLines ? implode("\n", $attemptLines) : 'No individual device attempt details were available.';
require_once __DIR__ . '/corporate-mail.php';
$issues = ['location_permission_denied'=>'Location permission unavailable', 'calls_permission_denied'=>'Call permission unavailable', 'location_services_off'=>'Device location switched off', 'location_not_updated'=>'Location update unavailable', 'mobile_data_off'=>'Connectivity update unavailable'];
$issue = $issues[$type] ?? 'Monitoring update unavailable';
$attemptRows = [];
foreach ($failedAttemptsInput as $i => $attempt) {
    if (!is_array($attempt)) continue;
    $reason = (string)($attempt['failureReason'] ?? 'No response; the device state could not be confirmed');
    $attemptRows['Attempt '.($i+1)] = fsm_mail_ist($attempt['eventAt'] ?? '').' — '.$reason;
}
$body = fsm_corporate_mail([
    'title'=>$issue, 'employeeName'=>$name, 'employeeId'=>$employeeId,
    'username'=>sanitize_text_field((string)($input['username'] ?? 'Not recorded')),
    'department'=>sanitize_text_field((string)($input['department'] ?? '')),
    'designation'=>sanitize_text_field((string)($input['designation'] ?? '')),
    'occurredAt'=>$occurredAt, 'category'=>$type, 'severity'=>'critical',
    'message'=>$message.' Device GPS or connectivity state is confirmed only when reported by the device. A missing update alone does not establish that the employee switched a service off.',
    'link'=>'https://echelbee.in/fsm-portal/?incident='.rawurlencode($alertId),
], ['Consecutive failed attempts'=>"$count / $failureThreshold", 'Last successful update'=>empty($input['lastSuccessfulUpdate']) ? 'No confirmed update recorded' : fsm_mail_ist($input['lastSuccessfulUpdate'])] + $attemptRows);
if (!wp_mail('support@echelbee.in', mb_substr("Ech El Bee | $name | $issue",0,200), $body, ['Content-Type: text/html; charset=UTF-8', 'From: Ech El Bee Pixel 2 Paper <support@echelbee.in>', 'Reply-To: support@echelbee.in'])) reply(503, false);
add_option($key, time(), '', false);
reply(200, true);
