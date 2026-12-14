<?php
declare(strict_types=1);
$GLOBALS['fsmNotificationReply'] = '{"sent":false}';
ob_start(static function (string $output): string { return $GLOBALS['fsmNotificationReply']; }, 0, PHP_OUTPUT_HANDLER_CLEANABLE);
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
function fsm_notification_reply(int $status, bool $sent): void { http_response_code($status); $GLOBALS['fsmNotificationReply'] = json_encode(['sent'=>$sent]); exit; }
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fsm_notification_reply(405, false);
$raw = file_get_contents('php://input', false, null, 0, 16385);
if ($raw === false || strlen($raw) > 16384) fsm_notification_reply(413, false);
$input = json_decode($raw, true);
$runtimePath = dirname(__DIR__, 3) . '/fsm-backend/private/runtime.json';
$runtime = is_readable($runtimePath) ? json_decode(file_get_contents($runtimePath), true) : [];
$secret = $runtime['mailSecret'] ?? ''; $when = $_SERVER['HTTP_X_FSM_TIME'] ?? ''; $signature = $_SERVER['HTTP_X_FSM_SIGNATURE'] ?? '';
if (!is_array($input) || !is_string($secret) || strlen($secret) < 32 || !ctype_digit($when) || abs(time()-(int)$when)>300 || !hash_equals(hash_hmac('sha256', $when.'.'.$raw, $secret), $signature)) fsm_notification_reply(403, false);
$to = $input['to'] ?? ''; $id = $input['notificationId'] ?? '';
if (!is_string($to) || !filter_var($to, FILTER_VALIDATE_EMAIL) || !preg_match('/^[a-f0-9]{64}$/', $id)) fsm_notification_reply(400, false);
define('WP_USE_THEMES', false); define('DOING_AJAX', true);
require_once __DIR__.'/../../wp-load.php'; require_once __DIR__.'/corporate-mail.php';
$key='fsm_notification_mail_'.$id;
global $wpdb; $lock=substr($key,0,64);
if ((int)$wpdb->get_var($wpdb->prepare('SELECT GET_LOCK(%s, 5)', $lock)) !== 1) fsm_notification_reply(503, false);
register_shutdown_function(static function () use ($wpdb,$lock) { $wpdb->get_var($wpdb->prepare('SELECT RELEASE_LOCK(%s)', $lock)); });
wp_cache_delete($key,'options');
if (get_option($key,false)!==false) fsm_notification_reply(200,true);
$subject = sanitize_text_field('Ech El Bee | '.($input['employeeName'] ?? '').' | '.($input['title'] ?? 'Notification'));
if (!wp_mail($to, mb_substr($subject,0,200), fsm_corporate_mail($input), ['Content-Type: text/html; charset=UTF-8', 'From: Ech El Bee Pixel 2 Paper <support@echelbee.in>', 'Reply-To: support@echelbee.in'])) fsm_notification_reply(503,false);
add_option($key,time(),'',false);
fsm_notification_reply(200,true);
