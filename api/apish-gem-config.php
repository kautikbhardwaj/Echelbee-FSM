<?php
declare(strict_types=1);

const FIREBASE_PROJECT_ID = 'ech-el-bee-fsm';
const FIREBASE_WEB_API_KEY = 'AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I';
const APISH_MONTHLY_CALL_CAP = 900;

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, max-age=0');
header('X-Content-Type-Options: nosniff');
$origin = $_SERVER['HTTP_ORIGIN'] ?? '';
$allowedOrigins = [
    'https://echelbee.in',
    'https://www.echelbee.in',
    'http://localhost:8080',
    'http://127.0.0.1:8080',
];
if ($origin !== '' && !in_array($origin, $allowedOrigins, true)) {
    respond(403, ['message' => 'This portal origin is not allowed.']);
}
if ($origin !== '') {
    header('Access-Control-Allow-Origin: ' . $origin);
    header('Vary: Origin');
    header('Access-Control-Allow-Headers: Authorization, Content-Type, Accept');
    header('Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS');
}
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') {
    http_response_code(204);
    exit;
}

function respond(int $status, array $payload): never
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
    exit;
}

function firebaseRequest(string $url, ?string $idToken = null, ?array $body = null): array
{
    $handle = curl_init($url);
    $headers = ['Accept: application/json'];
    if ($idToken !== null) $headers[] = 'Authorization: Bearer ' . $idToken;
    if ($body !== null) $headers[] = 'Content-Type: application/json';
    curl_setopt_array($handle, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTPHEADER => $headers,
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT => 8,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_POST => $body !== null,
        CURLOPT_CUSTOMREQUEST => $body === null ? 'GET' : 'POST',
        CURLOPT_POSTFIELDS => $body === null ? null : json_encode($body),
    ]);
    $raw = curl_exec($handle);
    $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    $error = curl_error($handle);
    curl_close($handle);
    if (!is_string($raw) || $error !== '') throw new RuntimeException('Could not verify the signed-in Admin session.');
    $decoded = json_decode($raw, true);
    if (!is_array($decoded)) throw new RuntimeException('Firebase returned an unreadable response.');
    if ($status < 200 || $status >= 300) throw new RuntimeException('Firebase rejected the Admin session (' . $status . ').');
    return $decoded;
}

function fieldValue(array $document, string $name, mixed $default = null): mixed
{
    $value = $document['fields'][$name] ?? null;
    if (!is_array($value)) return $default;
    foreach (['stringValue', 'booleanValue', 'integerValue', 'doubleValue', 'timestampValue'] as $type) {
        if (array_key_exists($type, $value)) return $value[$type];
    }
    return $default;
}

function privatePaths(): array
{
    $documentRoot = realpath((string) ($_SERVER['DOCUMENT_ROOT'] ?? ''));
    if (!is_string($documentRoot) || $documentRoot === '') {
        throw new RuntimeException('Hosting did not provide a document root for private key storage.');
    }
    $directory = dirname($documentRoot) . DIRECTORY_SEPARATOR . '.echelbee_fsm_private';
    if (is_link($directory)) throw new RuntimeException('Private key storage cannot use a symbolic link.');
    if (!is_dir($directory) && !@mkdir($directory, 0700, true) && !is_dir($directory)) {
        throw new RuntimeException('Hosting could not create private key storage outside the website folder.');
    }
    @chmod($directory, 0700);
    $realDirectory = realpath($directory);
    if (!is_string($realDirectory) || str_starts_with($realDirectory . DIRECTORY_SEPARATOR, rtrim($documentRoot, DIRECTORY_SEPARATOR) . DIRECTORY_SEPARATOR)) {
        throw new RuntimeException('Private key storage must be outside the public website folder.');
    }
    return [
        'directory' => $realDirectory,
        'key' => $realDirectory . DIRECTORY_SEPARATOR . 'apish-gem.json',
        'usage' => $realDirectory . DIRECTORY_SEPARATOR . 'apish-gem-usage.json',
    ];
}

function readStoredKey(array $paths): string
{
    if (!is_file($paths['key']) || is_link($paths['key'])) return '';
    $value = json_decode((string) @file_get_contents($paths['key']), true);
    $key = is_array($value) ? (string) ($value['apiKey'] ?? '') : '';
    return preg_match('/^ash_[A-Za-z0-9_-]{16,300}$/', $key) ? $key : '';
}

function authenticateAdmin(): void
{
    $authorization = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (!preg_match('/^Bearer\s+(.+)$/i', $authorization, $match)) respond(401, ['message' => 'Sign in as an Admin to manage this connection.']);
    $identity = firebaseRequest(
        'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=' . FIREBASE_WEB_API_KEY,
        null,
        ['idToken' => trim($match[1])]
    );
    $uid = (string) ($identity['users'][0]['localId'] ?? '');
    if ($uid === '') respond(401, ['message' => 'Your Admin session could not be verified.']);
    $user = firebaseRequest(
        'https://firestore.googleapis.com/v1/projects/' . FIREBASE_PROJECT_ID . '/databases/(default)/documents/users/' . rawurlencode($uid),
        trim($match[1])
    );
    if (fieldValue($user, 'role') !== 'admin' || fieldValue($user, 'accountStatus') !== 'active') {
        respond(403, ['message' => 'Only an active Admin can manage the GeM connection.']);
    }
}

function usageSummary(array $paths): array
{
    $month = gmdate('Y-m');
    $state = is_file($paths['usage']) ? json_decode((string) @file_get_contents($paths['usage']), true) : null;
    if (!is_array($state) || ($state['month'] ?? '') !== $month) $state = ['month' => $month, 'calls' => 0, 'lastCallAt' => 0];
    return [
        'month' => $month,
        'calls' => max(0, (int) ($state['calls'] ?? 0)),
        'monthlyCap' => APISH_MONTHLY_CALL_CAP,
        'lastCallAt' => max(0, (int) ($state['lastCallAt'] ?? 0)),
    ];
}

try {
    authenticateAdmin();
    $paths = privatePaths();
    $method = strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'GET'));
    if ($method === 'GET') {
        $usage = usageSummary($paths);
        respond(200, [
            'configured' => readStoredKey($paths) !== '',
            'provider' => 'API.SH GeM',
            'monthlyCalls' => $usage['calls'],
            'monthlyCap' => $usage['monthlyCap'],
            'usageMonth' => $usage['month'],
            'nextCallAfter' => $usage['lastCallAt'] > 0 ? $usage['lastCallAt'] + 3600 : null,
        ]);
    }
    if ($method === 'POST') {
        $raw = (string) file_get_contents('php://input');
        if (strlen($raw) > 8192) respond(413, ['message' => 'The API key submission is too large.']);
        $body = json_decode($raw, true);
        $key = is_array($body) ? trim((string) ($body['apiKey'] ?? '')) : '';
        if (!preg_match('/^ash_[A-Za-z0-9_-]{16,300}$/', $key)) {
            respond(400, ['message' => 'That does not look like an API.SH key. The key must start with ash_.']);
        }
        $temporary = $paths['key'] . '.' . bin2hex(random_bytes(8)) . '.tmp';
        $saved = @file_put_contents($temporary, json_encode(['apiKey' => $key, 'savedAt' => gmdate(DATE_ATOM)], JSON_UNESCAPED_SLASHES), LOCK_EX);
        if ($saved === false || !@rename($temporary, $paths['key'])) {
            @unlink($temporary);
            respond(500, ['message' => 'Hosting could not save the key in private storage outside the website folder.']);
        }
        @chmod($paths['key'], 0600);
        respond(200, ['configured' => true, 'message' => 'API.SH GeM key saved to private server storage.']);
    }
    if ($method === 'DELETE') {
        if (is_file($paths['key']) && !@unlink($paths['key'])) respond(500, ['message' => 'Hosting could not remove the saved API key.']);
        respond(200, ['configured' => false, 'message' => 'API.SH GeM key removed.']);
    }
    respond(405, ['message' => 'Use GET, POST or DELETE.']);
} catch (Throwable $error) {
    respond(500, ['message' => $error->getMessage()]);
}
