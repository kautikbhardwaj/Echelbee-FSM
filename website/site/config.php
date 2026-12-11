<?php
// ─────────────────────────────────────────────────────────────────
//  ECH EL BEE — Shared Config
//  Loads credentials from .env file so nothing sensitive is in code
// ─────────────────────────────────────────────────────────────────

function loadEnv(string $path): void {
    if (!file_exists($path)) return;
    $lines = file($path, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
    foreach ($lines as $line) {
        $line = trim($line);
        if ($line === '' || $line[0] === '#') continue;
        if (strpos($line, '=') === false) continue;
        [$key, $value] = explode('=', $line, 2);
        $key   = trim($key);
        $value = trim($value);
        // Strip surrounding quotes if present
        if (preg_match('/^"(.*)"$/s', $value, $m)) $value = $m[1];
        if (preg_match("/^'(.*)'$/s", $value, $m)) $value = $m[1];
        if (!isset($_ENV[$key])) {
            $_ENV[$key] = $value;
            putenv("$key=$value");
        }
    }
}

// Search for .env — works whether included from root or a subdirectory
$candidates = [
    __DIR__ . '/.env',
    dirname(__DIR__) . '/.env',
    dirname(dirname(__DIR__)) . '/.env',
];
foreach ($candidates as $path) {
    if (file_exists($path)) { loadEnv($path); break; }
}

// ── Helper: read env var with a fallback ──────────────────────────
function env(string $key, string $default = ''): string {
    return $_ENV[$key] ?? getenv($key) ?: $default;
}

// ── Database ──────────────────────────────────────────────────────
define('DB_HOST',     env('DB_HOST',     'localhost'));
define('DB_NAME',     env('DB_NAME'));
define('DB_USER',     env('DB_USER'));
define('DB_PASS',     env('DB_PASS'));

// ── Anthropic AI ─────────────────────────────────────────────────
define('ANTHROPIC_KEY', env('ANTHROPIC_KEY'));

// ── Admin ─────────────────────────────────────────────────────────
define('ADMIN_USERNAME', env('ADMIN_USERNAME'));
define('ADMIN_PASSWORD', env('ADMIN_PASSWORD'));

// ── Email ─────────────────────────────────────────────────────────
define('SUPPORT_EMAIL', env('SUPPORT_EMAIL', 'support@echelbee.in'));
define('FROM_EMAIL',    env('FROM_EMAIL',    'noreply@echelbee.in'));

// ── Shared DB connector ───────────────────────────────────────────
function getDB(): PDO {
    static $pdo = null;
    if ($pdo) return $pdo;
    try {
        $pdo = new PDO(
            'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
            DB_USER, DB_PASS,
            [
                PDO::ATTR_ERRMODE            => PDO::ERRMODE_EXCEPTION,
                PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            ]
        );
    } catch (PDOException $e) {
        http_response_code(500);
        echo json_encode(['error' => 'Database connection failed']);
        exit;
    }
    return $pdo;
}
