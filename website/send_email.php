<?php
// MilesWeb / WordPress handler: email the support team and create a service
// work order directly in Firestore without deploying a Cloud Function.
ini_set('display_errors', '0');
header('Content-Type: application/json; charset=UTF-8');

function echelbee_form_reply($success, $message, $status = 200) {
    http_response_code($status);
    echo json_encode(array('success' => $success, 'message' => $message), JSON_UNESCAPED_UNICODE);
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    echelbee_form_reply(false, 'Direct access is not permitted.', 405);
}

$wpLoad = __DIR__ . '/wp-load.php';
if (!is_readable($wpLoad)) {
    error_log('[Echelbee website forms] WordPress bootstrap unavailable.');
    echelbee_form_reply(false, 'We could not send your request right now. Please try again later.', 503);
}
require_once $wpLoad;

function echelbee_form_value($key, $maxLength = 2000, $singleLine = false) {
    $value = $_POST[$key] ?? '';
    if (!is_string($value)) return '';
    $value = trim(stripslashes(strip_tags($value)));
    $value = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u', '', $value);
    if ($singleLine) $value = preg_replace('/[\r\n\t ]+/u', ' ', $value);
    if (function_exists('mb_substr')) return mb_substr($value, 0, $maxLength, 'UTF-8');
    return substr($value, 0, $maxLength);
}


try {
    $formType = strtolower(echelbee_form_value('form_type', 30, true));
    $toEmail = sanitize_email(function_exists('echelbee_intake_setting')
        ? echelbee_intake_setting('SUPPORT_EMAIL', 'support@echelbee.in') : 'support@echelbee.in');
    if (!is_email($toEmail)) $toEmail = 'support@echelbee.in';
    $requestId = echelbee_form_value('fsmRequestId', 48, true);

    if ($formType === 'service_call') {
        $organization = echelbee_form_value('organizationName', 150, true);
        $address = echelbee_form_value('organizationAddress', 500);
        $department = echelbee_form_value('department', 150, true);
        $contact = echelbee_form_value('contactPersonName', 150, true);
        $make = echelbee_form_value('machineMake', 100, true);
        $model = echelbee_form_value('machineModel', 150, true);
        $serial = echelbee_form_value('machineSerialNumber', 150, true);
        $name = $organization !== '' ? $organization : echelbee_form_value('customerName', 150, true);
        $emailInput = echelbee_form_value('customerEmail', 254, true);
        $email = sanitize_email($emailInput);
        $phone = echelbee_form_value('contactNumber', 40, true);
        $location = echelbee_form_value('customerLocation', 300, true);
        $issue = echelbee_form_value('issueDescription', 5000, false);
        $machineId = echelbee_form_value('machineId', 800, true);
        if (echelbee_form_value('website', 200, true) !== '') {
            echelbee_form_reply(true, 'Service request received.', 200);
        }
        $legacyForm = !array_key_exists('organizationName', $_POST);
        if ($name === '' || $phone === '' || $location === '' || $issue === '' || $make === '' ||
            (!$legacyForm && ($address === '' || $contact === ''))) {
            echelbee_form_reply(false, 'Please complete all required fields.', 422);
        }
        if ($emailInput !== '' && !is_email($email)) {
            echelbee_form_reply(false, 'Please enter a valid email address.', 422);
        }
        if ($machineId !== '' && function_exists('echelbee_validate_service_machine_selection')
            && !echelbee_validate_service_machine_selection($machineId, $name, $address)) {
            echelbee_form_reply(false, 'Please choose a saved machine belonging to this organization and address, or enter a new machine.', 422);
        }
        $digits = preg_replace('/\D/', '', $phone);
        if (strlen($digits) < 7 || strlen($digits) > 15 || !preg_match('/^[+0-9() .-]+$/', $phone)) {
            echelbee_form_reply(false, 'Please enter a valid contact number.', 422);
        }
        if (!preg_match('/^web_[a-f0-9]{32}$/i', $requestId)) {
            // A stable content/time key prevents duplicate work orders on a retry
            // from the existing website form, which does not expose a request ID.
            $bucket = (string) floor(time() / 3600);
            $requestId = 'web_' . substr(hash('sha256', json_encode(array($name, $email, $digits, $address, $department, $location, $make, $model, $serial, $machineId, $issue, $bucket), JSON_INVALID_UTF8_SUBSTITUTE)), 0, 32);
        }
        if (!function_exists('echelbee_queue_service_request')) {
            echelbee_form_reply(false, 'Service requests are temporarily unavailable. Please call +91 78910 10104.', 503);
        }
        $requestId = strtolower($requestId);
        $clientIp = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
        $rateDecision = echelbee_intake_rate_limit($clientIp, $requestId);
        if ($rateDecision === null) {
            echelbee_form_reply(false, 'We could not send your request right now. Please try again later.', 503);
        }
        if ($rateDecision === false) {
            echelbee_form_reply(false, 'Please wait a moment before sending another request.', 429);
        }
        $subject = 'Service call request - ' . preg_replace('/[\r\n]+/', ' ', $name);
        $message = "New service call request\n\n"
            . "Organization: {$name}\nOrganization address: {$address}\nDepartment: " . ($department !== '' ? $department : 'Not provided') . "\nContact person: {$contact}\n"
            . "Contact number: {$phone}\nLocation: {$location}\n"
            . "Machine make: {$make}\nMachine name / model: {$model}\nMachine serial number: {$serial}\n"
            . ($email !== '' ? "Email: {$email}\n" : '')
            . ($machineId !== '' ? "Machine reference: {$machineId}\n" : '')
            . "\nIssue description:\n{$issue}\n\nSubmitted from echelbee.in";
        $saved = echelbee_queue_service_request($requestId, array(
            'name' => $name, 'email' => $email, 'phone' => $phone, 'location' => $location,
            'address' => $address, 'department' => $department, 'contact' => $contact, 'make' => $make, 'model' => $model, 'serial' => $serial,
            'issue' => $issue, 'machineId' => $machineId, 'to' => $toEmail,
            'subject' => $subject, 'message' => $message,
        ));
        if (!$saved) {
            echelbee_form_reply(false, 'We could not receive your request. Please try again or call +91 78910 10104.', 503);
        }
        if (function_exists('spawn_cron')) spawn_cron(time());
        echelbee_form_reply(true, 'Service request received. We will contact you soon.', 202);
    } elseif ($formType === 'contact' || $formType === '') {
        $name = echelbee_form_value('name', 150, true);
        $email = sanitize_email(echelbee_form_value('email', 254, true));
        $phone = echelbee_form_value('phone', 60, true);
        $body = echelbee_form_value('message', 5000, false);
        if ($name === '' || $email === '' || $body === '') {
            echelbee_form_reply(false, 'Please complete your name, email, and message.', 422);
        }
        if (!is_email($email)) echelbee_form_reply(false, 'Please enter a valid email address.', 422);
        $subject = 'Website contact request - ' . preg_replace('/[\r\n]+/', ' ', $name);
        $message = "New website contact request\n\nName: {$name}\nEmail: {$email}\n"
            . 'Phone: ' . ($phone !== '' ? $phone : 'Not provided') . "\n\nMessage:\n{$body}\n\nSubmitted from echelbee.in";
        $successMessage = 'Thank you for your message! We will get back to you soon.';
    } else {
        echelbee_form_reply(false, 'This form could not be identified. Please refresh the page and try again.', 400);
    }

    $mailError = '';
    add_action('wp_mail_failed', function ($error) use (&$mailError) {
        if (is_wp_error($error)) $mailError = (string) $error->get_error_message();
    }, 10, 1);
    $mailSent = wp_mail($toEmail, $subject, $message);
    if (!$mailSent) {
        $safeError = preg_replace('/[\r\n\t]+/', ' ', $mailError);
        $safeError = preg_replace('/[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}/', '[email]', $safeError);
        $safeError = preg_replace('/\b(password|passwd|secret|token)\b\s*[:=]\s*\S+/i', '$1=[redacted]', $safeError);
        error_log('[Echelbee website forms] Email delivery failed: ' . substr($safeError, 0, 300));
        if ($formType !== 'service_call') {
            echelbee_form_reply(false, 'We could not send your request right now. Please try again later.', 503);
        }
    }
    echelbee_form_reply(true, $successMessage, 200);
} catch (Throwable $error) {
    error_log('[Echelbee website forms] Handler error: ' . substr(preg_replace('/[\r\n\t]+/', ' ', $error->getMessage()), 0, 200));
    echelbee_form_reply(false, 'We could not send your request right now. Please try again later.', 500);
}

