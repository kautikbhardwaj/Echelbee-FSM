<?php
declare(strict_types=1);
function fsm_mail_escape($value): string { return htmlspecialchars((string)$value, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }
function fsm_mail_ist($value): string {
    if (!is_string($value) || trim($value) === '') return 'Time unavailable';
    try { return (new DateTimeImmutable((string)$value))->setTimezone(new DateTimeZone('Asia/Kolkata'))->format('d M Y, h:i:s A') . ' IST'; }
    catch (Throwable $error) { return 'Time unavailable'; }
}
function fsm_corporate_subject(array $data): string {
    $machine = str_starts_with((string)($data['category'] ?? ''), 'machine');
    $prefix = $machine ? 'FSM MACHINE' : (($data['severity'] ?? '') === 'critical' ? 'FSM CRITICAL' : (str_contains((string)($data['category'] ?? ''),'approval') ? 'FSM APPROVAL' : 'FSM ALERT'));
    $name = trim((string)($machine ? ($data['machineSerialNumber'] ?? 'Machine record') : ($data['employeeName'] ?? '')));
    return '['.$prefix.'] '.($name !== '' ? $name.' - ' : '').(string)($data['title'] ?? 'Notification');
}
function fsm_corporate_mail(array $data, array $rows = []): string {
    $severity = ucfirst((string)($data['severity'] ?? 'warning'));
    $title = fsm_mail_escape($data['title'] ?? 'FSM notification');
    $name = fsm_mail_escape($data['employeeName'] ?? 'Employee');
    $fields = ['Machine serial' => $data['machineSerialNumber'] ?? '', 'Employee' => $data['employeeName'] ?? '', 'Username' => $data['username'] ?? 'Not recorded', 'Employee ID' => $data['employeeId'] ?? '', 'Department' => $data['department'] ?? '', 'Designation' => $data['designation'] ?? '', 'Time' => fsm_mail_ist($data['occurredAt'] ?? ''), 'Category' => str_replace('_', ' ', (string)($data['category'] ?? ''))] + $rows;
    $details = '';
    foreach ($fields as $label => $value) { if ((string)$value !== '') $details .= '<tr><td style="padding:9px;border-bottom:1px solid #eee;color:#65716e">'.fsm_mail_escape($label).'</td><td style="padding:9px;border-bottom:1px solid #eee">'.fsm_mail_escape($value).'</td></tr>'; }
    $link = (string)($data['link'] ?? 'https://echelbee.in/fsm-portal/');
    if (!str_starts_with($link, 'https://echelbee.in/fsm-portal/')) $link = 'https://echelbee.in/fsm-portal/';
    return '<!doctype html><html><body style="margin:0;background:#f7f5ef;font-family:Arial,sans-serif;color:#26312d"><table role="presentation" width="100%"><tr><td align="center" style="padding:28px 12px"><table role="presentation" width="620" style="max-width:100%;background:white;border:1px solid #e7e2d8;border-radius:16px"><tr><td style="padding:25px;background:#26312d;color:#fff"><strong style="font-size:22px">ECH EL BEE</strong><br><span style="font-size:12px;letter-spacing:2px">PIXEL 2 PAPER</span></td></tr><tr><td style="padding:28px"><p style="color:#ad5630">'.fsm_mail_escape($severity).'</p><h1 style="font-size:23px">'.$title.'</h1><p>'.nl2br(fsm_mail_escape($data['message'] ?? '')).'</p><table width="100%" style="border-collapse:collapse;font-size:14px">'.$details.'</table><p style="margin-top:28px"><a href="'.fsm_mail_escape($link).'" style="background:#b35c32;color:#fff;padding:13px 20px;text-decoration:none;border-radius:8px">Review in FSM portal</a></p><p style="font-size:12px;color:#6b7570">This is a system notification. Sign in to review details and record the action taken.</p></td></tr></table></td></tr></table></body></html>';
}
