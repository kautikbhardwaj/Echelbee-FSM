<?php
declare(strict_types=1);

const FIREBASE_PROJECT_ID = 'ech-el-bee-fsm';
const FIREBASE_WEB_API_KEY = 'AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I';
const MAX_SOURCE_COUNT = 2;
const MAX_PAGE_COUNT = 3;
const MAX_BODY_BYTES = 4194304;
const USER_AGENT = 'EchElBeePublicTenderMonitor/1.0 (+https://echelbee.in/fsm-portal/)';
const APISH_MONTHLY_CALL_CAP = 900;
const APISH_MIN_INTERVAL_SECONDS = 3600;

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, max-age=0');
header('X-Content-Type-Options: nosniff');
if (function_exists('set_time_limit')) @set_time_limit(80);
$origin = $_SERVER['HTTP_ORIGIN'] ?? '';
$allowedOrigins = [
    'https://echelbee.in',
    'https://www.echelbee.in',
    'http://localhost:8080',
    'http://127.0.0.1:8080',
];
if (in_array($origin, $allowedOrigins, true)) {
    header('Access-Control-Allow-Origin: ' . $origin);
    header('Vary: Origin');
    header('Access-Control-Allow-Headers: Authorization, Content-Type, Accept');
    header('Access-Control-Allow-Methods: POST, OPTIONS');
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

function firebaseRequest(string $url, string $idToken, ?array $body = null): array
{
    $handle = curl_init($url);
    $headers = ['Accept: application/json'];
    if ($idToken !== '') $headers[] = 'Authorization: Bearer ' . $idToken;
    if ($body !== null) {
        $headers[] = 'Content-Type: application/json';
    }
    curl_setopt_array($handle, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTPHEADER => $headers,
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT => 5,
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
    if (!is_string($raw) || $error !== '') {
        throw new RuntimeException('Could not verify the signed-in Admin session.');
    }
    $decoded = json_decode($raw, true);
    if (!is_array($decoded)) {
        throw new RuntimeException('Firebase returned an unreadable response.');
    }
    if ($status < 200 || $status >= 300) {
        throw new RuntimeException('Firebase rejected the request (' . $status . ').');
    }
    return $decoded;
}

function patchFirestoreDocument(string $url, string $idToken, array $fields): void
{
    $query = implode('&', array_map(
        static fn(string $name): string => 'updateMask.fieldPaths=' . rawurlencode($name),
        array_keys($fields)
    ));
    $separator = str_contains($url, '?') ? '&' : '?';
    $handle = curl_init($url . $separator . $query);
    curl_setopt_array($handle, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTPHEADER => [
            'Authorization: Bearer ' . $idToken,
            'Accept: application/json',
            'Content-Type: application/json',
        ],
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT => 5,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_CUSTOMREQUEST => 'PATCH',
        CURLOPT_POSTFIELDS => json_encode(['fields' => $fields]),
    ]);
    $raw = curl_exec($handle);
    $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    $error = curl_error($handle);
    curl_close($handle);
    if (!is_string($raw) || $error !== '' || $status < 200 || $status >= 300) {
        throw new RuntimeException('Could not apply the source crawl cooldown.');
    }
}

function limitedText(string $value, int $max): string
{
    return function_exists('mb_substr')
        ? mb_substr($value, 0, $max, 'UTF-8')
        : substr($value, 0, $max);
}

function fieldValue(array $document, string $name, mixed $default = null): mixed
{
    $value = $document['fields'][$name] ?? null;
    if (!is_array($value)) return $default;
    foreach ([
        'stringValue', 'booleanValue', 'integerValue', 'doubleValue',
        'timestampValue', 'referenceValue',
    ] as $type) {
        if (array_key_exists($type, $value)) return $value[$type];
    }
    if (isset($value['arrayValue']['values'])) {
        return array_map(static function (array $item): mixed {
            foreach (['stringValue', 'booleanValue', 'integerValue'] as $type) {
                if (array_key_exists($type, $item)) return $item[$type];
            }
            return null;
        }, $value['arrayValue']['values']);
    }
    return $default;
}

function publicIpv4(string $host): string
{
    if (filter_var($host, FILTER_VALIDATE_IP)) {
        throw new RuntimeException('IP-address sources are not allowed.');
    }
    $addresses = gethostbynamel($host);
    if (!is_array($addresses) || count($addresses) === 0) {
        throw new RuntimeException('The source host could not be resolved.');
    }
    foreach ($addresses as $address) {
        if (!filter_var(
            $address,
            FILTER_VALIDATE_IP,
            FILTER_FLAG_IPV4 | FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE
        )) {
            throw new RuntimeException('The source host resolves to a restricted network.');
        }
    }
    return $addresses[0];
}

function fetchPublicUrl(string $url, string $expectedHost, bool $allowNotFound = false, ?string $cookieFile = null, int $timeoutSeconds = 5, ?string $pinnedIpv4 = null): array
{
    $parts = parse_url($url);
    if (!is_array($parts) ||
        strtolower((string) ($parts['scheme'] ?? '')) !== 'https' ||
        strtolower((string) ($parts['host'] ?? '')) !== strtolower($expectedHost) ||
        isset($parts['user']) || isset($parts['pass']) ||
        isset($parts['port']) && (int) $parts['port'] !== 443) {
        throw new RuntimeException('The requested page is outside the approved HTTPS host.');
    }
    $ip = $pinnedIpv4 ?? publicIpv4($expectedHost);
    $handle = curl_init($url);
    $options = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_CONNECTTIMEOUT => min(5, max(2, $timeoutSeconds)),
        CURLOPT_TIMEOUT => max(4, $timeoutSeconds),
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
        CURLOPT_SSL_VERIFYPEER => true,
        CURLOPT_SSL_VERIFYHOST => 2,
        CURLOPT_RESOLVE => [$expectedHost . ':443:' . $ip],
        CURLOPT_USERAGENT => USER_AGENT,
        CURLOPT_HTTPHEADER => ['Accept: text/html,application/xhtml+xml,text/plain;q=0.8'],
        CURLOPT_MAXFILESIZE => MAX_BODY_BYTES,
    ];
    if ($cookieFile !== null) {
        $options[CURLOPT_COOKIEFILE] = $cookieFile;
        $options[CURLOPT_COOKIEJAR] = $cookieFile;
    }
    curl_setopt_array($handle, $options);
    $body = curl_exec($handle);
    $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    $type = strtolower((string) curl_getinfo($handle, CURLINFO_CONTENT_TYPE));
    $error = curl_error($handle);
    curl_close($handle);
    if (!is_string($body) || $error !== '') {
        throw new RuntimeException('The public page could not be fetched safely.');
    }
    if ($allowNotFound && $status === 404) {
        return ['body' => '', 'contentType' => $type, 'status' => $status];
    }
    if ($status < 200 || $status >= 300 || strlen($body) > MAX_BODY_BYTES) {
        throw new RuntimeException('The public page returned an unavailable response.');
    }
    return ['body' => $body, 'contentType' => $type, 'status' => $status];
}

function robotsAllows(string $url, string $host): bool
{
    static $robotsCache = [];
    if (!array_key_exists($host, $robotsCache)) {
        $robotsCache[$host] = fetchPublicUrl('https://' . $host . '/robots.txt', $host, true);
    }
    $robots = $robotsCache[$host];
    if (($robots['status'] ?? 0) === 404) return true;
    // A branded HTML fallback is not a robots policy. Fail closed instead of
    // treating it as an empty policy, which is common on SPA-hosted domains.
    if (!str_contains((string) ($robots['contentType'] ?? ''), 'text/plain')) return false;
    $path = (string) (parse_url($url, PHP_URL_PATH) ?: '/');
    $query = (string) (parse_url($url, PHP_URL_QUERY) ?? '');
    if ($query !== '') $path .= '?' . $query;
    $lines = preg_split('/\r?\n/', $robots['body']) ?: [];
    $active = false;
    $rules = [];
    foreach ($lines as $rawLine) {
        $line = trim(explode('#', $rawLine, 2)[0]);
        if ($line === '' || !str_contains($line, ':')) continue;
        [$key, $value] = array_map('trim', explode(':', $line, 2));
        $key = strtolower($key);
        if ($key === 'user-agent') {
            $active = ($value === '*' || stripos(USER_AGENT, $value) !== false);
            continue;
        }
        if ($active && in_array($key, ['allow', 'disallow'], true) && $value !== '') {
            $rules[] = ['kind' => $key, 'path' => $value];
        }
    }
    $matched = null;
    foreach ($rules as $rule) {
        $rulePath = $rule['path'];
        $anchored = str_ends_with($rulePath, '$');
        if ($anchored) $rulePath = substr($rulePath, 0, -1);
        $pattern = preg_quote($rulePath, '~');
        $pattern = str_replace('\\*', '.*', $pattern);
        $pattern = '~^' . $pattern . ($anchored ? '$' : '') . '~';
        $specificity = strlen(str_replace(['*', '$'], '', $rulePath));
        if (preg_match($pattern, $path) === 1 &&
            ($matched === null || $specificity > $matched['specificity'] ||
                ($specificity === $matched['specificity'] && $rule['kind'] === 'allow'))) {
            $matched = $rule + ['specificity' => $specificity];
        }
    }
    return $matched === null || $matched['kind'] === 'allow';
}

function officialTenderLink(string $href, string $baseUrl, string $sourceHost): ?string
{
    $href = trim(html_entity_decode($href, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    if ($href === '') return null;
    if (!preg_match('/^https?:\/\//i', $href) && !str_starts_with($href, '//')) {
        return absoluteSameHostUrl($href, $baseUrl, $sourceHost);
    }
    if (str_starts_with($href, '//')) $href = 'https:' . $href;
    $parts = parse_url($href);
    if (!is_array($parts) || strtolower((string) ($parts['scheme'] ?? '')) !== 'https') return null;
    $host = strtolower((string) ($parts['host'] ?? ''));
    $allowedHosts = [
        'bidplus.gem.gov.in', 'gem.gov.in', 'eprocure.gov.in',
        'eproc.rajasthan.gov.in', 'shpp.rajasthan.gov.in',
        'doitc.rajasthan.gov.in', 'nicsi.nic.in',
    ];
    if (!in_array($host, $allowedHosts, true) || isset($parts['user']) || isset($parts['pass'])) return null;
    return 'https://' . $host . (string) ($parts['path'] ?? '/') .
        (isset($parts['query']) ? '?' . $parts['query'] : '');
}

function tenderDivision(string $text): ?string
{
    $text = trim(preg_replace('/\s+/', ' ', $text) ?? $text);
    if (preg_match('/\b(computer operator|data entry|manpower|labour supply|job basis|training programme|construction work)\b/i', $text) === 1) return null;
    $mfd = preg_match('/\b(mfd|mfp|printer|plotter|photocopier|photocopy|copier|multifunction(?:al)?(?:\s+(?:printer|copier|device))?|toner(?:\s+cartridge)?|ink cartridge|scanner|xerox|fax machine|passbook printer|dot matrix printer|barcode printer|printer cartridge|drum unit|fuser unit)\b/i', $text) === 1;
    $it = preg_match('/\b(laptop|notebook computer|desktop computer|computer system|computer hardware|server|workstation|pc hardware|monitor|router|network switch|network equipment|firewall|cyber.?security|software(?: licence| license)?|database|cloud services|information technology|it hardware|data center|storage appliance|ups system)\b/i', $text) === 1;
    if ($mfd && $it) return 'MFD + IT';
    if ($mfd) return 'MFD';
    if ($it) return 'IT';
    return null;
}

function rajasthanCityFromText(string $text): string
{
    static $cities = [
        'Abu Road', 'Ajmer', 'Alwar', 'Banswara', 'Baran', 'Barmer', 'Beawar',
        'Bharatpur', 'Bhilwara', 'Bikaner', 'Bundi', 'Chittorgarh', 'Churu',
        'Dausa', 'Deeg', 'Dholpur', 'Didwana', 'Dungarpur', 'Hanumangarh',
        'Jaipur', 'Jaisalmer', 'Jalore', 'Jhalawar', 'Jhunjhunu', 'Jodhpur',
        'Karauli', 'Kekri', 'Kota', 'Nagaur', 'Pali', 'Phalodi', 'Pratapgarh',
        'Rajsamand', 'Sawai Madhopur', 'Sikar', 'Sirohi', 'Sri Ganganagar',
        'Tonk', 'Udaipur',
    ];
    $matchedCity = '';
    $matchedOffset = PHP_INT_MAX;
    foreach ($cities as $city) {
        if (preg_match('/\b' . preg_quote($city, '/') . '\b/i', $text, $match, PREG_OFFSET_CAPTURE) === 1 &&
            $match[0][1] < $matchedOffset) {
            $matchedCity = $city;
            $matchedOffset = $match[0][1];
        }
    }
    return $matchedCity;
}

function parseTenderDeadline(string $value): ?string
{
    $value = trim(preg_replace('/\s+/', ' ', $value) ?? $value);
    if ($value === '') return null;
    $formats = [
        'd-m-Y h:i:s A', 'd-m-Y h:i A', 'd-m-Y g:i A', 'd-m-Y H:i:s', 'd-m-Y H:i',
        'd/m/Y h:i:s A', 'd/m/Y h:i A', 'd/m/Y g:i A', 'd/m/Y H:i:s', 'd/m/Y H:i',
        'd-M-Y h:i:s A', 'd-M-Y h:i A', 'd-M-Y g:i A', 'd-M-Y H:i:s', 'd-M-Y H:i',
        'd-F-Y h:i:s A', 'd-F-Y h:i A', 'd-F-Y g:i A', 'd-F-Y H:i:s', 'd-F-Y H:i',
        'Y-m-d H:i:s', 'Y-m-d H:i',
        'd-m-Y', 'd/m/Y', 'Y-m-d',
    ];
    foreach ($formats as $format) {
        $date = DateTimeImmutable::createFromFormat('!' . $format, $value, new DateTimeZone('Asia/Kolkata'));
        if ($date instanceof DateTimeImmutable) {
            $errors = DateTimeImmutable::getLastErrors();
            if ($errors === false || ($errors['warning_count'] === 0 && $errors['error_count'] === 0)) return $date->format(DATE_ATOM);
        }
    }
    try {
        return (new DateTimeImmutable($value, new DateTimeZone('Asia/Kolkata')))
            ->setTimezone(new DateTimeZone('Asia/Kolkata'))
            ->format(DATE_ATOM);
    } catch (Throwable) {
        return null;
    }
}

function extractTenderRows(string $html, string $pageUrl, string $sourceHost, array $source): array
{
    if (!class_exists(DOMDocument::class)) throw new RuntimeException('The hosting PHP installation lacks its HTML parser.');
    $old = libxml_use_internal_errors(true);
    $dom = new DOMDocument();
    $dom->loadHTML('<?xml encoding="UTF-8">' . $html, LIBXML_NOWARNING | LIBXML_NOERROR);
    libxml_clear_errors();
    libxml_use_internal_errors($old);
    $xpath = new DOMXPath($dom);
    $out = [];
    foreach ($xpath->query('//table//tr') ?: [] as $row) {
        $cells = [];
        foreach ($xpath->query('./th|./td', $row) ?: [] as $cell) {
            $cells[] = trim(preg_replace('/\s+/', ' ', (string) $cell->textContent) ?? '');
        }
        if (count($cells) < 2) continue;
        $rowText = implode(' | ', $cells);

        $number = '';
        if (preg_match('/GEM\s*\/\s*\d{4}\s*\/\s*B\s*\/\s*\d+/i', $rowText, $m)) {
            $number = preg_replace('/\s+/', '', $m[0]) ?? $m[0];
        } elseif (preg_match('/\b\d{4}_[A-Z][A-Z0-9]*_\d{4,}_\d+\b/i', $rowText, $m)) {
            $number = $m[0];
        } else {
            foreach (array_slice($cells, 0, 3) as $cell) {
                if (preg_match('/\b(?=[A-Z0-9().\/&_-]{7,}\b)(?=.*\d)(?=.*[A-Z])[A-Z0-9][A-Z0-9().\/&_-]{6,}\b/i', $cell, $m)) {
                    $number = rtrim($m[0], '.,;:');
                    break;
                }
            }
        }
        if ($number === '') continue;

        $title = '';
        foreach ($xpath->query('.//a[@href]', $row) ?: [] as $anchor) {
            $candidate = trim(preg_replace('/\s+/', ' ', (string) $anchor->textContent) ?? '');
            $candidate = trim($candidate, " \t\n\r\0\x0B[]");
            // Rajasthan appends the local notice reference before the actual
            // description in the clickable link text, e.g. "TN-25157 ...".
            $candidate = preg_replace('/^[A-Z]{1,8}-\d{2,}\s+/i', '', $candidate) ?? $candidate;
            if (strlen($candidate) >= 12 && strlen($candidate) <= 900 &&
                tenderDivision($candidate) !== null) {
                $title = trim($candidate);
                break;
            }
        }
        $titleCells = count($cells) > 5 ? array_slice($cells, 4, -1) : $cells;
        foreach ($title === '' ? $titleCells : [] as $cell) {
            $candidate = trim(preg_replace('/\b' . preg_quote($number, '/') . '\b/i', '', $cell) ?? $cell, " |\t\n\r\0\x0B-–—:[]");
            $candidate = preg_replace('/\[\s*[A-Z]{1,8}-\d{2,}\s*\]\s*$/i', '', $candidate) ?? $candidate;
            if (strlen($candidate) > strlen($title) && strlen($candidate) >= 12 && strlen($candidate) <= 900 && tenderDivision($candidate) !== null) $title = $candidate;
        }
        if ($title === '') continue;
        $divisionMatch = tenderDivision($title);
        if ($divisionMatch === null) continue;
        $divisions = $divisionMatch === 'MFD + IT' ? ['MFD', 'IT'] : [$divisionMatch];
        $division = $divisions[0];
        $dates = [];
        foreach ($cells as $cell) {
            if (preg_match('/\b\d{1,2}[-\/](?:[A-Za-z]{3,9}|\d{1,2})[-\/]\d{4}\b/', $cell) || preg_match('/\b\d{4}-\d{2}-\d{2}\b/', $cell)) {
                $parsed = parseTenderDeadline($cell);
                if ($parsed !== null) $dates[] = $parsed;
            }
        }
        // Rajasthan eProc rows publish dates in this order: published, bid closing, opening.
        $publishedAt = $dates[0] ?? null;
        $deadline = $dates[1] ?? $dates[0] ?? null;
        $openingAt = $dates[2] ?? null;
        if ($deadline === null || strtotime($deadline) <= time()) continue;
        $noticeUrl = $pageUrl;
        foreach ($xpath->query('.//a[@href]', $row) ?: [] as $anchor) {
            $link = officialTenderLink((string) $anchor->getAttribute('href'), $pageUrl, $sourceHost);
            if ($link !== null) {
                $noticeUrl = $link;
                break;
            }
        }
        // Rajasthan's row links carry a short-lived server session token.
        // Keep the app's action link on the stable official register instead;
        // the displayed bid number identifies the notice there.
        $sourceUrl = $sourceHost === 'eproc.rajasthan.gov.in'
            ? $pageUrl
            : $noticeUrl;
        $buyerCell = trim((string) (end($cells) ?: ''));
        $buyer = $buyerCell !== ''
            ? $buyerCell
            : (string) ($source['buyerName'] ?? $source['sourceName'] ?? 'Government buyer');
        $state = trim((string) ($source['state'] ?? ''));
        if ($state === '' && preg_match('/\bRajasthan\b/i', (string) ($source['location'] ?? '')) === 1) $state = 'Rajasthan';
        // The tender title normally names the work site. Prefer it to the
        // buyer's office address, which can mention Jaipur for a bid at Kota,
        // Udaipur, Jodhpur, or another district.
        $city = '';
        if ($state === 'Rajasthan') {
            $city = rajasthanCityFromText($title);
            if ($city === '') $city = rajasthanCityFromText($buyer);
        }
        $location = $city !== '' ? $city . ', ' . $state : (string) ($source['location'] ?? '');
        $out[] = [
            'title' => limitedText($title, 720),
            'tenderNumber' => limitedText($number, 100),
            'buyer' => limitedText($buyer, 160),
            'division' => $division,
            'divisions' => $divisions,
            'sector' => $division === 'MFD' ? 'Printing and office equipment' : 'IT hardware and services',
            'location' => limitedText($location, 160),
            'state' => limitedText($state, 80),
            'city' => limitedText($city, 100),
            'publishedAt' => $publishedAt,
            'openingAt' => $openingAt,
            'description' => limitedText($title, 900),
            'applicationUrl' => $sourceUrl,
            'sourceName' => (string) ($source['sourceName'] ?? $sourceHost),
            'sourceUrl' => $sourceUrl,
            'deadlineAt' => $deadline,
        ];
    }
    return $out;
}

function gemValue(array $document, string $name, mixed $default = ''): mixed
{
    $value = $document[$name] ?? $default;
    return is_array($value) ? ($value[0] ?? $default) : $value;
}

function apishPrivatePaths(): array
{
    $documentRoot = realpath((string) ($_SERVER['DOCUMENT_ROOT'] ?? ''));
    if (!is_string($documentRoot) || $documentRoot === '') {
        throw new RuntimeException('Private API.SH storage is unavailable on this hosting account.');
    }
    $directory = dirname($documentRoot) . DIRECTORY_SEPARATOR . '.echelbee_fsm_private';
    $realDirectory = realpath($directory);
    if (!is_string($realDirectory)) {
        return ['key' => $directory . DIRECTORY_SEPARATOR . 'apish-gem.json', 'usage' => $directory . DIRECTORY_SEPARATOR . 'apish-gem-usage.json'];
    }
    if (!is_string($realDirectory) || str_starts_with($realDirectory . DIRECTORY_SEPARATOR, rtrim($documentRoot, DIRECTORY_SEPARATOR) . DIRECTORY_SEPARATOR)) {
        throw new RuntimeException('The API.SH key is not stored in private server storage.');
    }
    return [
        'key' => $realDirectory . DIRECTORY_SEPARATOR . 'apish-gem.json',
        'usage' => $realDirectory . DIRECTORY_SEPARATOR . 'apish-gem-usage.json',
    ];
}

function apishStoredKey(): string
{
    $paths = apishPrivatePaths();
    if (!is_file($paths['key']) || is_link($paths['key'])) return '';
    $stored = json_decode((string) @file_get_contents($paths['key']), true);
    $key = is_array($stored) ? (string) ($stored['apiKey'] ?? '') : '';
    return preg_match('/^ash_[A-Za-z0-9_-]{16,300}$/', $key) ? $key : '';
}

/** Reserves one provider request under a lock, enforcing an app-side monthly ceiling and hourly cadence. */
function reserveApishCall(): array
{
    $paths = apishPrivatePaths();
    $handle = @fopen($paths['usage'], 'c+');
    if (!is_resource($handle)) throw new RuntimeException('Could not read the API.SH usage limit.');
    try {
        if (!flock($handle, LOCK_EX)) throw new RuntimeException('Could not lock the API.SH usage limit.');
        rewind($handle);
        $state = json_decode((string) stream_get_contents($handle), true);
        $month = gmdate('Y-m');
        if (!is_array($state) || ($state['month'] ?? '') !== $month) {
            $state = ['month' => $month, 'calls' => 0, 'lastCallAt' => 0];
        }
        $calls = max(0, (int) ($state['calls'] ?? 0));
        $lastCallAt = max(0, (int) ($state['lastCallAt'] ?? 0));
        if ($calls >= APISH_MONTHLY_CALL_CAP) {
            return ['allowed' => false, 'reason' => 'The portal reached its 900 API.SH calls for this UTC month.', 'calls' => $calls, 'monthlyCap' => APISH_MONTHLY_CALL_CAP];
        }
        $secondsRemaining = APISH_MIN_INTERVAL_SECONDS - (time() - $lastCallAt);
        if ($lastCallAt > 0 && $secondsRemaining > 0) {
            return ['allowed' => false, 'reason' => 'API.SH is scheduled at most once per hour; the portal will use its public GeM scan in the meantime.', 'calls' => $calls, 'monthlyCap' => APISH_MONTHLY_CALL_CAP, 'retryAfterSeconds' => $secondsRemaining];
        }
        $calls++;
        $state = ['month' => $month, 'calls' => $calls, 'lastCallAt' => time()];
        rewind($handle);
        ftruncate($handle, 0);
        fwrite($handle, json_encode($state, JSON_UNESCAPED_SLASHES));
        fflush($handle);
        @chmod($paths['usage'], 0600);
        return ['allowed' => true, 'calls' => $calls, 'monthlyCap' => APISH_MONTHLY_CALL_CAP];
    } finally {
        @flock($handle, LOCK_UN);
        fclose($handle);
    }
}

/** Retrieves one Jaipur/Rajasthan GeM page through the API.SH server-side key. */
function scanGemApiShBids(array $source, int $locationCursor, int $page): array
{
    $key = apishStoredKey();
    if ($key === '') throw new RuntimeException('API.SH GeM is not configured.');
    $reservation = reserveApishCall();
    if (!$reservation['allowed']) {
        return [
            'status' => 'skipped',
            'reason' => $reservation['reason'],
            'calls' => (int) $reservation['calls'],
            'monthlyCap' => APISH_MONTHLY_CALL_CAP,
        ];
    }

    $cityOnly = ($locationCursor % 2) === 0;
    $today = new DateTimeImmutable('today', new DateTimeZone('Asia/Kolkata'));
    $params = [
        'state' => 'RAJASTHAN',
        'page' => max(1, $page),
        'end_from' => $today->format('Y-m-d'),
        'end_to' => $today->modify('+180 days')->format('Y-m-d'),
        'raw' => '0',
    ];
    if ($cityOnly) $params['city'] = 'JAIPUR';
    $url = 'https://api.api.sh/gem/v1/bids/by-location?' . http_build_query($params);
    $handle = curl_init($url);
    curl_setopt_array($handle, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTPHEADER => ['Accept: application/json', 'x-api-key: ' . $key],
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_TIMEOUT => 35,
        CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
        CURLOPT_SSL_VERIFYPEER => true,
        CURLOPT_SSL_VERIFYHOST => 2,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_MAXFILESIZE => MAX_BODY_BYTES,
        CURLOPT_USERAGENT => USER_AGENT,
    ]);
    $raw = curl_exec($handle);
    $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    $error = curl_error($handle);
    curl_close($handle);
    unset($key);
    if (!is_string($raw) || $error !== '' || strlen($raw) > MAX_BODY_BYTES) {
        throw new RuntimeException('API.SH could not return GeM bids. Check the key and API.SH account status.');
    }
    $decoded = json_decode($raw, true);
    if ($status === 404 && is_array($decoded)) {
        return [
            'status' => 'complete', 'tenders' => [], 'calls' => (int) $reservation['calls'],
            'monthlyCap' => APISH_MONTHLY_CALL_CAP, 'nextPage' => 1,
            'location' => $cityOnly ? 'Jaipur, Rajasthan' : 'Rajasthan',
            'total' => 0, 'creditsUsed' => 1,
        ];
    }
    if ($status < 200 || $status >= 300 || !is_array($decoded)) {
        $message = is_array($decoded) ? (string) ($decoded['error'] ?? '') : '';
        if ($status === 401 || $status === 403) throw new RuntimeException('API.SH rejected this key. Replace it with a GeM-enabled API key.');
        throw new RuntimeException('API.SH GeM request failed (' . $status . ')' . ($message !== '' ? ': ' . limitedText($message, 180) : '.'));
    }
    $bids = $decoded['bids'] ?? [];
    if (!is_array($bids)) throw new RuntimeException('API.SH returned an unsupported GeM response.');
    $tenders = [];
    foreach ($bids as $bid) {
        if (!is_array($bid) || ($bid['cancelled'] ?? false) === true) continue;
        $items = is_array($bid['items'] ?? null)
            ? array_values(array_filter(array_map(static fn(mixed $item): string => trim((string) $item), $bid['items'])))
            : [];
        $category = trim((string) ($bid['category'] ?? ''));
        $title = trim((string) ($bid['title'] ?? ''));
        if ($title === '') $title = $items[0] ?? $category;
        if ($title === '') continue;
        $searchText = implode(' ', [$title, $category, implode(' ', $items)]);
        $division = tenderDivision($searchText);
        if ($division === null) continue;
        $deadline = null;
        $endAt = trim((string) ($bid['end_at'] ?? ''));
        if ($endAt !== '') {
            try {
                $date = new DateTimeImmutable($endAt);
                if ($date->getTimestamp() <= time()) continue;
                $deadline = $date->setTimezone(new DateTimeZone('Asia/Kolkata'))->format(DATE_ATOM);
            } catch (Throwable) {
                continue;
            }
        } else {
            continue;
        }
        $number = trim((string) ($bid['bid_number'] ?? ''));
        if (!preg_match('/^GEM\/\d{4}\/B\/\d+$/i', $number)) continue;
        $buyer = implode(' · ', array_values(array_unique(array_filter([
            trim((string) ($bid['department'] ?? '')),
            trim((string) ($bid['ministry'] ?? '')),
        ]))));
        if ($buyer === '') $buyer = 'GeM buyer';
        $docUrl = trim((string) ($bid['document_url'] ?? ''));
        $docParts = parse_url($docUrl);
        if (!is_array($docParts) || strtolower((string) ($docParts['scheme'] ?? '')) !== 'https' ||
            strtolower((string) ($docParts['host'] ?? '')) !== 'bidplus.gem.gov.in') {
            $docUrl = 'https://bidplus.gem.gov.in/all-bids';
        }
        $tenders[] = [
            'title' => limitedText($title, 720),
            'tenderNumber' => $number,
            'buyer' => limitedText($buyer, 200),
            'division' => $division,
            'divisions' => $division === 'MFD + IT' ? ['MFD', 'IT'] : [$division],
            'sector' => $division === 'MFD' ? 'Printing, copier and office equipment' : 'IT hardware and services',
            'location' => $cityOnly ? 'Jaipur, Rajasthan' : 'Rajasthan',
            'state' => 'Rajasthan',
            'city' => $cityOnly ? 'Jaipur' : '',
            'quantity' => $bid['quantity'] ?? '',
            'publishedAt' => isset($bid['start_at']) ? (string) $bid['start_at'] : null,
            'openingAt' => null,
            'bidType' => (string) ($bid['type'] ?? 'GeM bid'),
            'description' => limitedText(implode(' · ', array_filter([$category, implode(', ', $items)])), 1200),
            'sourceName' => 'API.SH · GeM public bids',
            'sourceUrl' => $docUrl,
            'applicationUrl' => $docUrl,
            'deadlineAt' => $deadline,
            'sourceId' => (string) ($source['sourceId'] ?? ''),
            'apiProvider' => 'API.SH',
        ];
    }
    return [
        'status' => 'complete', 'tenders' => $tenders,
        'calls' => (int) $reservation['calls'], 'monthlyCap' => APISH_MONTHLY_CALL_CAP,
        'nextPage' => is_numeric($decoded['next_page'] ?? null) ? max(1, (int) $decoded['next_page']) : 1,
        'location' => $cityOnly ? 'Jaipur, Rajasthan' : 'Rajasthan',
        'total' => max(0, (int) ($decoded['total'] ?? 0)),
        'creditsUsed' => max(1, (int) ($decoded['credits_used'] ?? 1)),
    ];
}

/** Query GeM through the same public search flow used by its unauthenticated listing page. */
function scanGemPublicBids(array $source, string $idToken, int $cursor): array
{
    $host = 'bidplus.gem.gov.in';
    $startUrl = 'https://' . $host . '/all-bids';
    $cookieFile = tempnam(sys_get_temp_dir(), 'eb-gem-');
    if (!is_string($cookieFile)) throw new RuntimeException('Could not start the GeM public search session.');
    @chmod($cookieFile, 0600);
    try {
        // Keep the listing page and its CSRF-protected AJAX request on the
        // same public server address so the cookie/token pair stays aligned.
        $ip = publicIpv4($host);
        $page = fetchPublicUrl($startUrl, $host, false, $cookieFile, 5, $ip);
        $csrf = '';
        if (preg_match("/csrf_bd_gem_nk'\\s*:\\s*'([a-f0-9]{16,80})'/i", $page['body'], $match)) {
            $csrf = $match[1];
        }
        if ($csrf === '') throw new RuntimeException('GeM did not expose its public listing search token.');

        $terms = fieldValue($source, 'searchTerms', [
            'printer', 'multifunction printer', 'multifunction device', 'photocopier',
            'photocopy machine', 'A3 copier', 'printer maintenance', 'toner cartridge',
            'ink cartridge', 'document scanner', 'laptop', 'desktop computer',
            'server', 'network switch', 'router', 'firewall', 'software licence',
            'IT hardware', 'UPS',
        ]);
        if (!is_array($terms) || count($terms) === 0) {
            throw new RuntimeException('No GeM product search terms are configured.');
        }
        $terms = array_values(array_filter(array_map(
            static fn(mixed $term): string => trim((string) $term),
            $terms
        ), static fn(string $term): bool => $term !== '' && strlen($term) <= 80));
        if (count($terms) === 0) throw new RuntimeException('No usable GeM product search terms are configured.');

        $selectedTerms = [];
        for ($offset = 0; $offset < min(4, count($terms)); $offset++) {
            $selectedTerms[] = $terms[($cursor + $offset) % count($terms)];
        }
        $tenders = [];
        foreach ($selectedTerms as $term) {
            $payload = [
                'param' => ['searchBid' => $term, 'searchType' => 'fullText'],
                'filter' => [
                    'bidStatusType' => 'ongoing_bids',
                    'byType' => 'all',
                    'highBidValue' => '',
                    'byEndDate' => ['from' => '', 'to' => ''],
                    'sort' => 'Bid-End-Date-Oldest',
                ],
            ];
            $handle = curl_init('https://' . $host . '/all-bids-data');
            curl_setopt_array($handle, [
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_CONNECTTIMEOUT => 5,
                CURLOPT_TIMEOUT => 20,
                CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
                CURLOPT_SSL_VERIFYPEER => true,
                CURLOPT_SSL_VERIFYHOST => 2,
                CURLOPT_RESOLVE => [$host . ':443:' . $ip],
                CURLOPT_USERAGENT => USER_AGENT,
                CURLOPT_REFERER => $startUrl,
                CURLOPT_HTTPHEADER => [
                    'Accept: application/json, text/javascript, */*; q=0.01',
                    'Content-Type: application/x-www-form-urlencoded; charset=UTF-8',
                    'X-Requested-With: XMLHttpRequest',
                ],
                CURLOPT_COOKIEFILE => $cookieFile,
                CURLOPT_COOKIEJAR => $cookieFile,
                CURLOPT_POST => true,
                CURLOPT_POSTFIELDS => http_build_query([
                    'payload' => json_encode($payload, JSON_UNESCAPED_SLASHES),
                    'csrf_bd_gem_nk' => $csrf,
                ]),
            ]);
            $raw = curl_exec($handle);
            $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
            $error = curl_error($handle);
            curl_close($handle);
            if (!is_string($raw) || $error !== '' || $status < 200 || $status >= 300 || strlen($raw) > MAX_BODY_BYTES) {
                throw new RuntimeException('GeM public search did not return an available result page.');
            }
            $decoded = json_decode($raw, true);
            $docs = $decoded['response']['response']['docs']
                ?? $decoded['response']['docs']
                ?? $decoded['docs']
                ?? null;
            if ((int) ($decoded['code'] ?? 0) !== 200 || !is_array($docs)) {
                $responseCode = is_scalar($decoded['code'] ?? null)
                    ? (string) $decoded['code']
                    : 'missing';
                throw new RuntimeException('GeM public search returned an unsupported response (code ' . $responseCode . ').');
            }
            foreach ($docs as $doc) {
                if (!is_array($doc)) continue;
                $categoryParts = array_merge(
                    is_array($doc['bd_category_name'] ?? null) ? $doc['bd_category_name'] : [],
                    is_array($doc['b_category_name'] ?? null) ? $doc['b_category_name'] : []
                );
                $category = implode(', ', array_unique(array_filter(array_map(
                    static fn(mixed $value): string => trim((string) $value),
                    $categoryParts
                ))));
                $division = tenderDivision($category);
                $number = trim((string) gemValue($doc, 'b_bid_number'));
                $bidId = trim((string) gemValue($doc, 'b_id'));
                if ($division === null || !preg_match('/^GEM\/\d{4}\/B\/\d+$/i', $number) || !ctype_digit($bidId)) continue;
                $end = trim((string) gemValue($doc, 'final_end_date_sort'));
                $deadline = null;
                if ($end !== '') {
                    try {
                        $endDate = new DateTimeImmutable($end);
                        if ($endDate->getTimestamp() <= time()) continue;
                        $deadline = $endDate->setTimezone(new DateTimeZone('Asia/Kolkata'))->format(DATE_ATOM);
                    } catch (Throwable) {
                        $deadline = null;
                    }
                }
                $buyerParts = array_unique(array_filter([
                    trim((string) gemValue($doc, 'ba_official_details_deptName')),
                    trim((string) gemValue($doc, 'ba_official_details_minName')),
                ]));
                $buyer = implode(' · ', $buyerParts);
                if ($buyer === '') $buyer = 'GeM buyer';
                $bidType = (string) gemValue($doc, 'b_bid_type', '1');
                $detailPath = match ($bidType) {
                    '5' => 'showdirectradocumentPdf',
                    '2' => ((int) gemValue($doc, 'b_eval_type', 0) > 0 ? 'list-ra-schedules' : 'showradocumentPdf'),
                    default => 'showbidDocument',
                };
                $title = $category;
                $start = trim((string) gemValue($doc, 'final_start_date_sort'));
                $publishedAt = null;
                if ($start !== '') {
                    try { $publishedAt = (new DateTimeImmutable($start))->setTimezone(new DateTimeZone('Asia/Kolkata'))->format(DATE_ATOM); } catch (Throwable) {}
                }
                $quantity = trim((string) gemValue($doc, 'b_total_quantity'));
                $tenders[] = [
                    'title' => limitedText($title, 720),
                    'tenderNumber' => $number,
                    'buyer' => limitedText($buyer, 160),
                    'division' => $division,
                    'divisions' => $division === 'MFD + IT' ? ['MFD', 'IT'] : [$division],
                    'sector' => $division === 'MFD' ? 'Printing and office equipment' : 'IT hardware and services',
                    'location' => '',
                    'state' => '',
                    'city' => '',
                    'quantity' => $quantity,
                    'publishedAt' => $publishedAt,
                    'openingAt' => null,
                    'bidType' => $bidType === '1' ? 'Bid' : ($bidType === '2' ? 'Reverse auction' : 'GeM bid'),
                    'description' => limitedText($category, 900),
                    'sourceName' => (string) ($source['sourceName'] ?? 'GeM public bids'),
                    'sourceUrl' => 'https://' . $host . '/' . $detailPath . '/' . $bidId,
                    'applicationUrl' => 'https://' . $host . '/all-bids',
                    'deadlineAt' => $deadline,
                    'searchTerm' => $term,
                    'sourceId' => (string) ($source['sourceId'] ?? ''),
                ];
            }
            usleep(500000);
        }
        return ['tenders' => $tenders, 'terms' => $selectedTerms, 'nextCursor' => ($cursor + count($selectedTerms)) % count($terms)];
    } finally {
        @unlink($cookieFile);
    }
}

function absoluteSameHostUrl(string $href, string $baseUrl, string $host): ?string
{
    $href = trim(html_entity_decode($href, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    if ($href === '' || str_starts_with($href, '#') ||
        preg_match('/^(mailto:|tel:|javascript:|data:)/i', $href)) return null;
    $base = parse_url($baseUrl);
    if (!is_array($base)) return null;
    $href = preg_split('/#/', $href, 2)[0] ?? '';
    if ($href === '') return null;
    if (str_starts_with($href, '//')) $href = 'https:' . $href;
    if (preg_match('/^https?:\/\//i', $href)) {
        $target = parse_url($href);
        if (!is_array($target) ||
            strtolower((string) ($target['host'] ?? '')) !== strtolower($host) ||
            isset($target['user']) || isset($target['pass'])) return null;
        $path = (string) ($target['path'] ?? '/');
        $query = isset($target['query']) ? '?' . $target['query'] : '';
        return 'https://' . $host . $path . $query;
    }
    if (str_starts_with($href, '/')) $path = $href;
    else {
        $basePath = (string) ($base['path'] ?? '/');
        $path = rtrim(substr($basePath, 0, (int) strrpos($basePath, '/') + 1), '/') . '/' . $href;
    }
    $query = '';
    if (str_contains($path, '?')) [$path, $queryPart] = explode('?', $path, 2);
    else $queryPart = '';
    $segments = [];
    foreach (explode('/', $path) as $segment) {
        if ($segment === '' || $segment === '.') continue;
        if ($segment === '..') array_pop($segments);
        else $segments[] = $segment;
    }
    $normalized = '/' . implode('/', $segments);
    return 'https://' . $host . $normalized . ($queryPart === '' ? '' : '?' . $queryPart);
}

function pageDetails(string $html): array
{
    if (!class_exists(DOMDocument::class)) {
        throw new RuntimeException('The hosting PHP installation lacks its HTML parser.');
    }
    $previous = libxml_use_internal_errors(true);
    $dom = new DOMDocument();
    $dom->loadHTML('<?xml encoding="UTF-8">' . $html, LIBXML_NOWARNING | LIBXML_NOERROR);
    libxml_clear_errors();
    libxml_use_internal_errors($previous);
    $title = '';
    $description = '';
    foreach ($dom->getElementsByTagName('title') as $node) {
        $title = trim((string) $node->textContent);
        break;
    }
    foreach ($dom->getElementsByTagName('meta') as $meta) {
        $name = strtolower((string) $meta->getAttribute('name'));
        $property = strtolower((string) $meta->getAttribute('property'));
        if ($name === 'description' || $property === 'og:description') {
            $description = trim((string) $meta->getAttribute('content'));
            if ($description !== '') break;
        }
    }
    $anchors = [];
    foreach ($dom->getElementsByTagName('a') as $anchor) {
        $label = trim(preg_replace('/\s+/', ' ', (string) $anchor->textContent));
        if (strlen($label) >= 4 && strlen($label) <= 100) {
            $anchors[] = ['label' => $label, 'href' => (string) $anchor->getAttribute('href')];
        }
    }
    $body = $dom->getElementsByTagName('body')->item(0);
    $text = $body ? trim(preg_replace('/\s+/', ' ', (string) $body->textContent)) : '';
    return ['title' => $title, 'description' => $description, 'anchors' => $anchors, 'text' => $text];
}

function cleanOrganizationName(string $value): string
{
    $value = trim(html_entity_decode($value, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    $value = preg_replace('/\s*[|–—]\s*[^|–—]{2,60}$/u', '', $value) ?? $value;
    $value = preg_replace('/\s+/', ' ', strip_tags($value)) ?? '';
    return limitedText($value, 120);
}

try {
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') respond(405, ['message' => 'POST is required.']);
    $authorization = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (!preg_match('/^Bearer\s+(.+)$/i', $authorization, $match)) {
        respond(401, ['message' => 'Sign in as an Admin to run discovery.']);
    }
    $idToken = trim($match[1]);
    $body = json_decode((string) file_get_contents('php://input'), true);
    $runType = (string) ($body['runType'] ?? 'lead');
    $forceTenderScan = $runType === 'tender' && ($body['force'] ?? false) === true;
    if (!in_array($runType, ['lead', 'tender'], true)) {
        respond(400, ['message' => 'The discovery run type is invalid.']);
    }
    $sourceIds = is_array($body['sourceIds'] ?? null) ? array_values(array_unique($body['sourceIds'])) : [];
    if (count($sourceIds) < 1 || count($sourceIds) > MAX_SOURCE_COUNT) {
        respond(400, ['message' => 'Select between 1 and 2 approved sources.']);
    }
    $identity = firebaseRequest(
        'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=' . FIREBASE_WEB_API_KEY,
        '',
        ['idToken' => $idToken]
    );
    $uid = (string) ($identity['users'][0]['localId'] ?? '');
    if ($uid === '') respond(401, ['message' => 'Your Admin session could not be verified.']);
    $userUrl = 'https://firestore.googleapis.com/v1/projects/' . FIREBASE_PROJECT_ID .
        '/databases/(default)/documents/users/' . rawurlencode($uid);
    $userDocument = firebaseRequest($userUrl, $idToken);
    if (fieldValue($userDocument, 'role') !== 'admin' ||
        fieldValue($userDocument, 'accountStatus') !== 'active') {
        respond(403, ['message' => 'Only an active Admin can run lead discovery.']);
    }

    $candidates = [];
    $tenders = [];
    $sourceResults = [];
    foreach ($sourceIds as $sourceId) {
        if (!is_string($sourceId) || !preg_match('/^[A-Za-z0-9_-]{10,64}$/', $sourceId)) continue;
        $sourceUrl = 'https://firestore.googleapis.com/v1/projects/' . FIREBASE_PROJECT_ID .
            '/databases/(default)/documents/leadSources/' . rawurlencode($sourceId);
        try {
            $sourceDoc = firebaseRequest($sourceUrl, $idToken);
            $enabled = fieldValue($sourceDoc, 'enabled', false) === true;
            $reviewed = fieldValue($sourceDoc, 'termsReviewed', false) === true;
            if (!$enabled || !$reviewed) {
                $sourceResults[] = [
                    'sourceId' => $sourceId,
                    'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                    'status' => 'skipped',
                    'reason' => 'Source is disabled or not reviewed.',
                ];
                continue;
            }
            $sourceType = (string) fieldValue($sourceDoc, 'sourceType', '');
            $adapter = (string) fieldValue($sourceDoc, 'adapter', 'generic');
            $isTenderSource = $sourceType === 'government_tenders' &&
                in_array($adapter, ['public_tender_table', 'gem_public_search'], true);
            if (($runType === 'tender' && !$isTenderSource) ||
                ($runType === 'lead' && $sourceType !== 'lead_directory')) {
                $sourceResults[] = [
                    'sourceId' => $sourceId,
                    'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                    'status' => 'skipped',
                    'reason' => 'This source belongs to a different discovery workflow.',
                ];
                continue;
            }
            $host = strtolower((string) fieldValue($sourceDoc, 'domain', ''));
            $startUrl = (string) fieldValue($sourceDoc, 'startUrl', '');
            $startParts = parse_url($startUrl);
            if (!is_array($startParts) || $host === '' || strtolower((string) ($startParts['host'] ?? '')) !== $host) {
                throw new RuntimeException('The saved source host does not match its start URL.');
            }
            $runTimeField = $runType === 'tender' ? 'lastTenderRunAt' : 'lastLeadRunAt';
            $lastRunAt = (string) fieldValue($sourceDoc, $runTimeField, '');
            if ($lastRunAt === '' && fieldValue($sourceDoc, 'lastRunType', '') === $runType) {
                $lastRunAt = (string) fieldValue($sourceDoc, 'lastRunAt', '');
            }
            $lastRunSeconds = $lastRunAt === '' ? 0 : strtotime($lastRunAt);
            $cooldownSeconds = $runType === 'tender'
                ? ($forceTenderScan ? 120 : 900)
                : 3600;
            if ($lastRunSeconds !== false && $lastRunSeconds > time() - $cooldownSeconds) {
                $sourceResults[] = [
                    'sourceId' => $sourceId,
                    'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                    'status' => 'skipped',
                    'reason' => $runType === 'tender'
                        ? ($forceTenderScan
                            ? 'This source has a two-minute safety interval between on-demand scans.'
                            : 'This tender source has a 15-minute cooldown between automatic runs.')
                        : 'This lead source has a one-hour cooldown between runs.',
                ];
                continue;
            }
            $runTimestamp = ['timestampValue' => gmdate('c')];
            patchFirestoreDocument($sourceUrl, $idToken, [
                'lastRunAt' => $runTimestamp,
                $runTimeField => $runTimestamp,
                'lastRunType' => ['stringValue' => $runType],
            ]);
            if ($adapter === 'gem_public_search') {
                $apiShError = '';
                if (apishStoredKey() !== '') {
                    try {
                        $apiLocationCursor = max(0, (int) fieldValue($sourceDoc, 'apiShLocationCursor', 0));
                        $apiPage = max(1, (int) fieldValue($sourceDoc, 'apiShPage', 1));
                        $apiResult = scanGemApiShBids(
                            array_replace($sourceDoc, ['sourceId' => $sourceId]),
                            $apiLocationCursor,
                            $apiPage
                        );
                        if (($apiResult['status'] ?? '') === 'complete') {
                            $tenders = array_merge($tenders, $apiResult['tenders'] ?? []);
                            patchFirestoreDocument($sourceUrl, $idToken, [
                                'apiShLocationCursor' => ['integerValue' => (string) (($apiLocationCursor + 1) % 2)],
                                'apiShPage' => ['integerValue' => (string) ($apiResult['nextPage'] ?? 1)],
                            ]);
                            $sourceResults[] = [
                                'sourceId' => $sourceId,
                                'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', 'GeM public bids'),
                                'status' => 'complete',
                                'provider' => 'API.SH GeM',
                                'location' => (string) ($apiResult['location'] ?? 'Rajasthan'),
                                'page' => $apiPage,
                                'totalAvailable' => (int) ($apiResult['total'] ?? 0),
                                'tenderCount' => count($apiResult['tenders'] ?? []),
                                'creditsUsed' => (int) ($apiResult['creditsUsed'] ?? 1),
                                'monthlyCalls' => (int) ($apiResult['calls'] ?? 0),
                                'monthlyCallCap' => APISH_MONTHLY_CALL_CAP,
                            ];
                            continue;
                        }
                        $apiShError = (string) ($apiResult['reason'] ?? 'API.SH hourly limit reached.');
                    } catch (Throwable $apiError) {
                        $apiShError = limitedText($apiError->getMessage(), 220);
                    }
                }
                if (!robotsAllows($startUrl, $host)) {
                    $sourceResults[] = [
                        'sourceId' => $sourceId,
                        'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                        'status' => 'skipped',
                        'reason' => $apiShError !== ''
                            ? $apiShError . ' Public GeM fallback is disallowed by robots.txt.'
                            : 'robots.txt disallows the start page.',
                    ];
                    continue;
                }
                $cursor = max(0, (int) fieldValue($sourceDoc, 'queryCursor', 0));
                $gemResult = scanGemPublicBids(array_replace($sourceDoc, ['sourceId' => $sourceId]), $idToken, $cursor);
                $tenders = array_merge($tenders, $gemResult['tenders']);
                patchFirestoreDocument($sourceUrl, $idToken, [
                    'queryCursor' => ['integerValue' => (string) $gemResult['nextCursor']],
                ]);
                $sourceResults[] = [
                    'sourceId' => $sourceId,
                    'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                    'status' => 'complete',
                    'queries' => $gemResult['terms'],
                    'tenderCount' => count($gemResult['tenders']),
                    ...($apiShError !== '' ? ['apiShStatus' => $apiShError] : []),
                ];
                continue;
            }
            if (!robotsAllows($startUrl, $host)) {
                $sourceResults[] = [
                    'sourceId' => $sourceId,
                    'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                    'status' => 'skipped',
                    'reason' => 'robots.txt disallows the start page.',
                ];
                continue;
            }
            $isTenderSource = $adapter === 'public_tender_table';
            $pageCap = $isTenderSource ? 1 : min(MAX_PAGE_COUNT, max(1, (int) fieldValue($sourceDoc, 'maxPagesPerRun', MAX_PAGE_COUNT)));
            $queue = [$startUrl];
            $visited = [];
            $foundForSource = 0;
            $foundTendersForSource = 0;
            while (count($queue) > 0 && count($visited) < $pageCap && count($candidates) < 50) {
                $pageUrl = array_shift($queue);
                if (isset($visited[$pageUrl])) continue;
                $visited[$pageUrl] = true;
                if (!robotsAllows($pageUrl, $host)) continue;
                $pageTimeout = $host === 'eproc.rajasthan.gov.in' ? 20 : 5;
                $page = fetchPublicUrl($pageUrl, $host, false, null, $pageTimeout);
                if (!str_contains($page['contentType'], 'text/html') &&
                    !str_contains($page['contentType'], 'application/xhtml')) continue;
                if ($isTenderSource) {
                    $sourceInfo = [
                        'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', $host),
                        'buyerName' => (string) fieldValue($sourceDoc, 'buyerName', ''),
                        'location' => (string) fieldValue($sourceDoc, 'location', ''),
                        'state' => (string) fieldValue($sourceDoc, 'state', ''),
                    ];
                    foreach (extractTenderRows($page['body'], $pageUrl, $host, $sourceInfo) as $tender) {
                        $tender['sourceId'] = $sourceId;
                        $tenders[] = $tender;
                        $foundTendersForSource++;
                    }
                    continue;
                }
                $details = pageDetails($page['body']);
                $division = strtoupper((string) fieldValue($sourceDoc, 'division', 'MFD'));
                if (!in_array($division, ['MFD', 'IT'], true)) $division = 'MFD';
                $sector = (string) fieldValue($sourceDoc, 'sector', '');
                $location = (string) fieldValue($sourceDoc, 'location', '');
                $title = cleanOrganizationName($details['title']);
                $keywords = fieldValue($sourceDoc, 'keywords', []);
                $hasKeyword = !is_array($keywords) || count($keywords) === 0;
                foreach (is_array($keywords) ? $keywords : [] as $keyword) {
                    if ($keyword !== '' && stripos($details['text'], (string) $keyword) !== false) {
                        $hasKeyword = true;
                        break;
                    }
                }
                $generic = preg_match('/^(home|welcome|contact|about|privacy|terms|login|search|directory)$/i', $title) === 1;
                if ($title !== '' && !$generic && $hasKeyword) {
                    $candidates[] = [
                        'organizationName' => $title,
                        'division' => $division,
                        'sector' => $sector,
                        'location' => $location,
                        'website' => '',
                        'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', $host),
                        'sourceUrl' => $pageUrl,
                        'summary' => limitedText($details['description'] ?: $details['text'], 260),
                    ];
                    $foundForSource++;
                }
                foreach ($details['anchors'] as $anchor) {
                    $next = absoluteSameHostUrl($anchor['href'], $pageUrl, $host);
                    if ($next !== null && !isset($visited[$next]) && !in_array($next, $queue, true)) {
                        $queue[] = $next;
                    }
                }
                usleep(1000000);
            }
            $sourceResults[] = [
                'sourceId' => $sourceId,
                'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                'status' => 'complete',
                'pagesVisited' => count($visited),
                'candidateCount' => $foundForSource,
                'tenderCount' => $foundTendersForSource,
            ];
        } catch (Throwable $sourceError) {
            $sourceResults[] = [
                'sourceId' => $sourceId,
                'sourceName' => (string) fieldValue($sourceDoc, 'sourceName', ''),
                'status' => 'failed',
                'reason' => limitedText($sourceError->getMessage(), 240),
            ];
        }
    }
    respond(200, [
        'candidates' => $candidates,
        'tenders' => $tenders,
        'sourceResults' => $sourceResults,
        'message' => 'Public source scan completed for configured sources.',
    ]);
} catch (Throwable $error) {
    respond(500, ['message' => limitedText($error->getMessage(), 300)]);
}
