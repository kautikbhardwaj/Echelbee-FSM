<?php
// Patch only the service form fields in the existing WordPress theme template.
if (PHP_SAPI !== 'cli') exit(1);
$templatePath = $argv[1] ?? '';
$fieldsPath = $argv[2] ?? '';
$outputPath = $argv[3] ?? '';
$template = $templatePath !== '' ? file_get_contents($templatePath) : false;
$fields = $fieldsPath !== '' ? file_get_contents($fieldsPath) : false;
if ($template === false || $fields === false || $outputPath === '') exit(2);
$updated = preg_replace_callback(
    '~(<form\b[^>]*\bid=["\']serviceCallForm["\'][^>]*>)[\s\S]*?(<button\b[^>]*\bid=["\']serviceSubmitBtn["\'])~i',
    function ($parts) use ($fields) {
        return $parts[1] . "\n" . $fields . '            ' . $parts[2];
    },
    $template, 1, $replacements
);
if ($updated === null || $replacements !== 1) exit(3);
$script = <<<'JS'
    const machineField = document.getElementById('serviceMachineId');
    if (machineField) {
        machineField.value = new URLSearchParams(window.location.search).get('machine') || '';
    }
JS;
if (strpos($updated, "const machineField = document.getElementById('serviceMachineId');") === false) {
    $needle = "handleForm('serviceCallForm',";
    $offset = strpos($updated, $needle);
    if ($offset === false) exit(4);
    $updated = substr_replace($updated, $script . "\n    ", $offset, 0);
}
exit(file_put_contents($outputPath, $updated) === false ? 5 : 0);
