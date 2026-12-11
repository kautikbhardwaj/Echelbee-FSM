<?php
declare(strict_types=1);

const FIREBASE_PROJECT_ID = 'ech-el-bee-fsm';
const FIREBASE_WEB_API_KEY = 'AIzaSyDkme6JMft-RGQANDKiaxAvS-bzlBhR34I';
const SITE_HOST = 'echelbee.in';
const MAX_PAGES = 18;
const MAX_PAGE_BYTES = 1800000;
const PAGE_TIMEOUT = 5;
const MAX_PAGE_REDIRECTS = 4;
const GROWTH_AGENT_UA = 'EchElBeeGrowthAudit/1.0 (+https://echelbee.in/)';

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, max-age=0');
header('X-Content-Type-Options: nosniff');
if (function_exists('set_time_limit')) @set_time_limit(90);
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
    if (!is_string($raw) || $error !== '') {
        throw new RuntimeException('The signed-in Admin session could not be verified.');
    }
    $decoded = json_decode($raw, true);
    if (!is_array($decoded)) throw new RuntimeException('Firebase returned an unreadable response.');
    if ($status < 200 || $status >= 300) throw new RuntimeException('Firebase rejected the request (' . $status . ').');
    return $decoded;
}

function firestoreValue(array $document, string $field): mixed
{
    $value = $document['fields'][$field] ?? null;
    if (!is_array($value)) return null;
    foreach (['stringValue', 'booleanValue', 'integerValue', 'doubleValue'] as $type) {
        if (array_key_exists($type, $value)) return $value[$type];
    }
    return null;
}

function pageFetch(string $url): array
{
    $currentUrl = $url;
    for ($redirectCount = 0; $redirectCount <= MAX_PAGE_REDIRECTS; $redirectCount++) {
        $parts = parse_url($currentUrl);
        if (!is_array($parts) || strtolower((string) ($parts['scheme'] ?? '')) !== 'https' ||
            strtolower((string) ($parts['host'] ?? '')) !== SITE_HOST ||
            isset($parts['user']) || isset($parts['pass']) ||
            (isset($parts['port']) && (int) $parts['port'] !== 443)) {
            throw new RuntimeException('The audit is restricted to the Ech El Bee website.');
        }
        $host = SITE_HOST;
        $addresses = gethostbynamel($host);
        if (!is_array($addresses) || count($addresses) === 0) throw new RuntimeException('The website host could not be resolved.');
        foreach ($addresses as $address) {
            if (!filter_var($address, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4 | FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE)) {
                throw new RuntimeException('The website resolves to a restricted network.');
            }
        }
        $redirectLocation = null;
        $handle = curl_init($currentUrl);
        curl_setopt_array($handle, [
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_CONNECTTIMEOUT => PAGE_TIMEOUT,
            CURLOPT_TIMEOUT => PAGE_TIMEOUT,
            CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
            CURLOPT_HTTPHEADER => ['Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.5'],
            CURLOPT_USERAGENT => GROWTH_AGENT_UA,
            CURLOPT_RESOLVE => [$host . ':443:' . $addresses[0]],
            CURLOPT_MAXFILESIZE => MAX_PAGE_BYTES,
            CURLOPT_HEADERFUNCTION => static function ($curl, string $header) use (&$redirectLocation): int {
                if (stripos($header, 'Location:') === 0) {
                    $redirectLocation = trim(substr($header, strlen('Location:')));
                }
                return strlen($header);
            },
        ]);
        $body = curl_exec($handle);
        $status = (int) curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
        $type = (string) curl_getinfo($handle, CURLINFO_CONTENT_TYPE);
        $error = curl_error($handle);
        curl_close($handle);
        if (!is_string($body) || $error !== '') throw new RuntimeException('A website page could not be fetched.');
        if (strlen($body) > MAX_PAGE_BYTES) throw new RuntimeException('A website page exceeded the audit size limit.');

        if (in_array($status, [301, 302, 303, 307, 308], true) && is_string($redirectLocation) && $redirectLocation !== '') {
            if ($redirectCount >= MAX_PAGE_REDIRECTS) throw new RuntimeException('The website redirected too many times.');
            $nextUrl = normalizeSiteUrl($redirectLocation, $currentUrl);
            if ($nextUrl === null) throw new RuntimeException('The website redirected outside the approved domain.');
            if ($nextUrl === $currentUrl) throw new RuntimeException('The website returned a redirect loop.');
            $currentUrl = $nextUrl;
            continue;
        }

        return ['status' => $status, 'type' => $type, 'body' => $body, 'url' => $currentUrl];
    }
    throw new RuntimeException('The website redirected too many times.');
}

function normalizeSiteUrl(string $href, string $baseUrl): ?string
{
    $href = trim(html_entity_decode($href, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    if ($href === '' || str_starts_with($href, '#') || str_starts_with($href, '?') ||
        preg_match('/^(mailto:|tel:|javascript:|data:)/i', $href)) return null;
    $base = parse_url($baseUrl);
    if (!is_array($base)) return null;
    if (str_starts_with($href, '//')) $href = 'https:' . $href;
    elseif (str_starts_with($href, '/')) $href = 'https://' . SITE_HOST . $href;
    elseif (!preg_match('/^https?:\/\//i', $href)) {
        $path = (string) ($base['path'] ?? '/');
        $directory = substr($path, 0, (int) strrpos($path, '/') + 1);
        $href = 'https://' . SITE_HOST . $directory . $href;
    }
    $parts = parse_url($href);
    if (!is_array($parts) || strtolower((string) ($parts['host'] ?? '')) !== SITE_HOST) return null;
    if (isset($parts['user']) || isset($parts['pass']) || (isset($parts['port']) && (int) $parts['port'] !== 443)) return null;
    $path = (string) ($parts['path'] ?? '/');
    $path = preg_replace('#/{2,}#', '/', $path) ?? '/';
    if (preg_match('/\.(pdf|jpg|jpeg|png|gif|webp|svg|zip|docx?|xlsx?|pptx?|mp4|mp3|css|js|xml)$/i', $path)) return null;
    return 'https://' . SITE_HOST . $path;
}

function robotsRules(): array
{
    $response = pageFetch('https://' . SITE_HOST . '/robots.txt');
    if ($response['status'] === 404) return [];
    if ($response['status'] < 200 || $response['status'] >= 300) {
        throw new RuntimeException('robots.txt could not be checked; the audit stopped before crawling.');
    }
    $groups = [];
    $agents = [];
    $directives = [];
    $hasDirective = false;
    $flush = static function () use (&$groups, &$agents, &$directives, &$hasDirective): void {
        if ($agents !== []) $groups[] = ['agents' => $agents, 'directives' => $directives];
        $agents = [];
        $directives = [];
        $hasDirective = false;
    };
    foreach (preg_split('/\r?\n/', $response['body']) ?: [] as $line) {
        $line = trim(preg_replace('/\s*#.*$/', '', $line) ?? $line);
        if ($line === '') continue;
        if (preg_match('/^User-agent\s*:\s*(.+)$/i', $line, $match)) {
            if ($hasDirective) $flush();
            $agents[] = strtolower(trim($match[1]));
            continue;
        }
        if (preg_match('/^(Disallow|Allow)\s*:\s*(.*)$/i', $line, $match) && $agents !== []) {
            $path = trim($match[2]);
            if ($path !== '') {
                $directives[] = ['allow' => strtolower($match[1]) === 'allow', 'path' => $path];
                $hasDirective = true;
            }
        }
    }
    $flush();
    $rules = [];
    foreach ($groups as $group) {
        $matches = false;
        foreach ($group['agents'] as $agent) {
            if ($agent === '*' || str_contains(strtolower(GROWTH_AGENT_UA), $agent)) $matches = true;
        }
        if ($matches) $rules = array_merge($rules, $group['directives']);
    }
    return $rules;
}

function robotsAllowsPath(string $path, array $rules): bool
{
    $bestLength = -1;
    $allowed = true;
    foreach ($rules as $rule) {
        $pattern = (string) ($rule['path'] ?? '');
        if ($pattern === '') continue;
        $prefix = rtrim($pattern, '*$');
        if ($prefix === '' || !str_starts_with($path, $prefix)) continue;
        $specificity = strlen($prefix);
        if ($specificity > $bestLength ||
            ($specificity === $bestLength && ($rule['allow'] ?? false) === true)) {
            $bestLength = $specificity;
            $allowed = ($rule['allow'] ?? false) === true;
        }
    }
    return $allowed;
}

function textLength(string $value): int
{
    return function_exists('mb_strlen') ? mb_strlen($value, 'UTF-8') : strlen($value);
}

function sitemapUrls(): array
{
    $urls = [];
    try {
        $response = pageFetch('https://' . SITE_HOST . '/sitemap.xml');
        if ($response['status'] < 200 || $response['status'] >= 300) return [];
        $xml = new DOMDocument();
        $previous = libxml_use_internal_errors(true);
        $loaded = $xml->loadXML($response['body'], LIBXML_NONET | LIBXML_NOCDATA);
        libxml_clear_errors();
        libxml_use_internal_errors($previous);
        if (!$loaded) return [];
        foreach ($xml->getElementsByTagName('loc') as $location) {
            $candidate = normalizeSiteUrl((string) $location->textContent, 'https://' . SITE_HOST . '/');
            if ($candidate !== null) $urls[] = $candidate;
            if (count($urls) >= MAX_PAGES * 3) break;
        }
    } catch (Throwable) {
        return [];
    }
    return array_values(array_unique($urls));
}

function visibleText(DOMXPath $xpath): string
{
    foreach ($xpath->query('//script|//style|//noscript|//svg|//template') ?: [] as $node) {
        if ($node->parentNode !== null) $node->parentNode->removeChild($node);
    }
    return trim(preg_replace('/\s+/u', ' ', (string) $xpath->query('//body')->item(0)?->textContent) ?? '');
}

function pageAudit(string $url, array $response): array
{
    $doc = new DOMDocument();
    $previous = libxml_use_internal_errors(true);
    $doc->loadHTML('<?xml encoding="utf-8" ?>' . $response['body'], LIBXML_NONET | LIBXML_NOWARNING | LIBXML_NOERROR);
    libxml_clear_errors();
    libxml_use_internal_errors($previous);
    $xpath = new DOMXPath($doc);
    $title = trim((string) $xpath->query('//title')->item(0)?->textContent);
    $descriptionNode = $xpath->query('//meta[translate(@name,"DESCRIPTION","description")="description"]')->item(0);
    $description = trim((string) ($descriptionNode?->getAttribute('content') ?? ''));
    $canonicalNode = $xpath->query('//link[contains(concat(" ", normalize-space(translate(@rel,"CANONICAL","canonical")), " "), " canonical ")]')->item(0);
    $canonical = trim((string) ($canonicalNode?->getAttribute('href') ?? ''));
    $h1Nodes = $xpath->query('//h1');
    $h1Count = $h1Nodes?->length ?? 0;
    $h1Text = $h1Count > 0 ? trim((string) $h1Nodes?->item(0)?->textContent) : '';
    $viewport = $xpath->query('//meta[translate(@name,"VIEWPORT","viewport")="viewport"]')->length > 0;
    $lang = trim((string) $xpath->query('//html')->item(0)?->getAttribute('lang'));
    $robotsNode = $xpath->query('//meta[translate(@name,"ROBOTS","robots")="robots"]')->item(0);
    $robots = strtolower((string) ($robotsNode?->getAttribute('content') ?? ''));
    $schemaTypes = [];
    foreach ($xpath->query('//script[@type="application/ld+json"]') ?: [] as $script) {
        $data = json_decode((string) $script->textContent, true);
        if (!is_array($data)) continue;
        $queue = [$data];
        while ($queue !== []) {
            $item = array_pop($queue);
            if (!is_array($item)) continue;
            $types = $item['@type'] ?? null;
            foreach (is_array($types) ? $types : [$types] as $type) {
                if (is_string($type) && $type !== '') $schemaTypes[] = $type;
            }
            foreach ($item as $child) if (is_array($child)) $queue[] = $child;
        }
    }
    $schemaTypes = array_values(array_unique($schemaTypes));
    $text = visibleText($xpath);
    $words = preg_split('/\s+/u', $text, -1, PREG_SPLIT_NO_EMPTY) ?: [];
    $images = $xpath->query('//img');
    $imageCount = $images?->length ?? 0;
    $imageMissingAlt = 0;
    foreach ($images ?: [] as $image) {
        if (!$image->hasAttribute('alt') || trim($image->getAttribute('alt')) === '') $imageMissingAlt++;
    }
    $links = [];
    $hasPhoneCta = false;
    $hasWhatsAppCta = false;
    $hasQuoteCta = false;
    $linkNodes = $xpath->query('//a[@href]');
    foreach ($linkNodes ?: [] as $anchor) {
        $href = trim($anchor->getAttribute('href'));
        $label = strtolower(trim($anchor->textContent . ' ' . $href));
        if (str_starts_with(strtolower($href), 'tel:')) $hasPhoneCta = true;
        if (str_contains(strtolower($href), 'wa.me') || str_contains(strtolower($href), 'whatsapp')) $hasWhatsAppCta = true;
        if (preg_match('/quote|contact|service call|request|enquir/i', $label)) $hasQuoteCta = true;
        $next = normalizeSiteUrl($href, $url);
        if ($next !== null && $next !== $url) $links[] = $next;
    }
    $issues = [];
    $addIssue = static function (string $priority, string $title, string $detail, string $fix) use (&$issues): void {
        $issues[] = compact('priority', 'title', 'detail', 'fix');
    };
    if ($response['status'] < 200 || $response['status'] >= 300) {
        $addIssue('high', 'Page returned HTTP ' . $response['status'], 'Search engines and visitors may not be able to use this URL.', 'Check the page, redirect behavior, and server response.');
    }
    if ($title === '') $addIssue('high', 'Missing page title', 'This page has no readable title in its HTML.', 'Add a distinct title that clearly names the service and Jaipur where relevant.');
    elseif (textLength($title) > 65) $addIssue('medium', 'Title may be too long', 'The title is ' . textLength($title) . ' characters; search engines may shorten it.', 'Rewrite it to state the page topic and business name concisely.');
    if ($description === '') $addIssue('medium', 'Missing search description', 'The page has no meta description.', 'Add a truthful summary and a clear reason to visit this page.');
    elseif (textLength($description) > 180) $addIssue('low', 'Description may be long', 'The description is ' . textLength($description) . ' characters.', 'Keep the summary specific and concise; Google may choose a different snippet.');
    if ($h1Count === 0) $addIssue('high', 'Missing main heading', 'No H1 heading was found in the page HTML.', 'Add one visible heading that describes the page accurately.');
    elseif ($h1Count > 1) $addIssue('medium', 'Multiple main headings', 'Found ' . $h1Count . ' H1 headings.', 'Use a clear page-level heading and structure subtopics with H2/H3 headings.');
    if (!$viewport) $addIssue('medium', 'Mobile viewport tag missing', 'The page does not declare a viewport in its HTML.', 'Add a responsive viewport and review the page on a phone.');
    if ($lang === '') $addIssue('low', 'Page language is not declared', 'The HTML element has no lang attribute.', 'Set the language for the visible page content, such as en-IN where appropriate.');
    if ($canonical === '') $addIssue('medium', 'Canonical URL missing', 'The page does not identify its preferred URL.', 'Add a canonical link if this page has duplicate or alternate URL versions.');
    if (str_contains($robots, 'noindex')) $addIssue('high', 'Page asks search engines not to index it', 'The robots meta tag contains noindex.', 'Remove noindex only if this page should appear in public search.');
    if (count($words) < 120) $addIssue('medium', 'Very little readable page text', 'Only ' . count($words) . ' visible words were found in the fetched HTML.', 'Ensure the page explains the real service, coverage, process, and next step in crawlable text.');
    if ($imageMissingAlt > 0) $addIssue('low', 'Images without useful alt text', $imageMissingAlt . ' of ' . $imageCount . ' images have no non-empty alt text.', 'Write short descriptive alt text for meaningful images; leave decorative images empty intentionally.');
    if (!$hasPhoneCta && !$hasWhatsAppCta && !$hasQuoteCta) $addIssue('high', 'No clear contact action found', 'No phone, WhatsApp, quote, service, or contact link was detected.', 'Add a visible action that lets a visitor call, request a quote, or raise a service request.');
    $hasLocalSchema = count(array_intersect($schemaTypes, ['LocalBusiness', 'Organization', 'Store'])) > 0;
    if ($url === 'https://' . SITE_HOST . '/' && !$hasLocalSchema) $addIssue('medium', 'Business structured data not detected on homepage', 'No LocalBusiness, Organization, or Store JSON-LD type was found in the homepage HTML.', 'Add accurate structured data that matches the business details visible on the site.');
    if ($url === 'https://' . SITE_HOST . '/' && $hasPhoneCta === false) $addIssue('medium', 'Phone contact link not detected on homepage', 'A phone number may be visible as text but was not found as a tap-to-call link.', 'Make the published business phone number tappable on mobile.');
    return [
        'url' => $url,
        'status' => $response['status'],
        'title' => $title,
        'description' => $description,
        'h1' => $h1Text,
        'wordCount' => count($words),
        'imageCount' => $imageCount,
        'imagesMissingAlt' => $imageMissingAlt,
        'schemaTypes' => $schemaTypes,
        'internalLinkCount' => count(array_unique($links)),
        'hasPhoneCta' => $hasPhoneCta,
        'hasWhatsAppCta' => $hasWhatsAppCta,
        'hasQuoteOrServiceCta' => $hasQuoteCta,
        'issues' => $issues,
        'discoveredUrls' => array_values(array_unique($links)),
    ];
}

try {
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') respond(405, ['message' => 'POST is required.']);
    if (!function_exists('curl_init') || !class_exists(DOMDocument::class)) {
        respond(503, ['message' => 'The hosting PHP setup needs cURL and DOM enabled for website audits.']);
    }
    $authorization = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (!preg_match('/^Bearer\s+(.+)$/i', $authorization, $match)) respond(401, ['message' => 'Sign in as an Admin to run the website audit.']);
    $idToken = trim($match[1]);
    $identity = firebaseRequest(
        'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=' . FIREBASE_WEB_API_KEY,
        '',
        ['idToken' => $idToken]
    );
    $uid = (string) ($identity['users'][0]['localId'] ?? '');
    if ($uid === '') respond(401, ['message' => 'Your Admin session could not be verified.']);
    $user = firebaseRequest(
        'https://firestore.googleapis.com/v1/projects/' . FIREBASE_PROJECT_ID . '/databases/(default)/documents/users/' . rawurlencode($uid),
        $idToken
    );
    if (firestoreValue($user, 'role') !== 'admin' || firestoreValue($user, 'accountStatus') !== 'active') {
        respond(403, ['message' => 'Only an active Admin can run this website audit.']);
    }

    $robots = robotsRules();
    $urls = ['https://' . SITE_HOST . '/'];
    $urls = array_merge($urls, sitemapUrls());
    $queue = array_values(array_unique($urls));
    $visited = [];
    $pages = [];
    $allIssues = [];
    $skippedByRobots = 0;
    while ($queue !== [] && count($visited) < MAX_PAGES) {
        $url = array_shift($queue);
        if (isset($visited[$url])) continue;
        $parts = parse_url($url);
        $path = (string) ($parts['path'] ?? '/');
        if (!robotsAllowsPath($path, $robots)) {
            $skippedByRobots++;
            continue;
        }
        $visited[$url] = true;
        try {
            $response = pageFetch($url);
            if (!str_contains(strtolower($response['type']), 'text/html') && !str_contains(strtolower($response['type']), 'xhtml')) continue;
            $page = pageAudit((string) ($response['url'] ?? $url), $response);
            foreach ($page['discoveredUrls'] as $next) {
                if (!isset($visited[$next]) && !in_array($next, $queue, true) && count($queue) < MAX_PAGES * 4) $queue[] = $next;
            }
            unset($page['discoveredUrls']);
            foreach ($page['issues'] as $issue) {
                $issue['url'] = $url;
                $allIssues[] = $issue;
            }
            $pages[] = $page;
        } catch (Throwable $pageError) {
            $allIssues[] = [
                'priority' => 'medium',
                'title' => 'Could not inspect this page',
                'detail' => $pageError->getMessage(),
                'fix' => 'Check that the page is public, available, and served from the main website domain.',
                'url' => $url,
            ];
        }
    }
    $priorityRank = ['high' => 0, 'medium' => 1, 'low' => 2];
    usort($allIssues, static fn(array $a, array $b): int => ($priorityRank[$a['priority']] ?? 3) <=> ($priorityRank[$b['priority']] ?? 3));
    $penalties = ['high' => 14, 'medium' => 6, 'low' => 2];
    $pageScores = [];
    foreach ($pages as $page) {
        $score = 100;
        foreach ($page['issues'] as $issue) $score -= $penalties[$issue['priority']] ?? 1;
        $pageScores[] = max(0, $score);
    }
    $score = count($pageScores) > 0 ? (int) round(array_sum($pageScores) / count($pageScores)) : 0;
    respond(200, [
        'site' => 'https://' . SITE_HOST,
        'scannedAt' => gmdate('c'),
        'pagesScanned' => count($pages),
        'pagesLimit' => MAX_PAGES,
        'robotsBlockedPages' => $skippedByRobots,
        'score' => $score,
        'issues' => array_slice($allIssues, 0, 100),
        'pages' => $pages,
        'message' => 'Website checks completed. Treat recommendations as review items, not ranking guarantees.',
    ]);
} catch (Throwable $error) {
    respond(500, ['message' => $error->getMessage()]);
}
