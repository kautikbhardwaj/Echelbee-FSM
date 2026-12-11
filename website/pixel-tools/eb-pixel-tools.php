<?php
/**
 * Plugin Name: Ech El Bee Pixel Tools
 * Description: Privacy-first document utilities and SEO-friendly Pixel Tools pages.
 * Version: 1.1.2
 */

if (!defined('ABSPATH')) { exit; }

function ebpt_catalog() {
    return array(
        'image-to-pdf' => array('title' => 'Images to PDF', 'category' => 'Convert', 'icon' => '▧', 'description' => 'Combine JPG, PNG, WebP and common phone photos into a clean, print-ready PDF.', 'how' => 'Choose images, arrange their order, select page size and orientation, then download the PDF.', 'faq' => 'Image files are processed in your browser. HEIC support depends on the phone browser; convert HEIC to JPG first if it cannot be opened.'),
        'word-to-pdf' => array('title' => 'Word to PDF', 'category' => 'Convert', 'icon' => 'W', 'description' => 'Create a readable, text-focused PDF from a DOCX file in your browser.', 'how' => 'Select a DOCX file and create a printable PDF from its paragraphs and common tables.', 'faq' => 'This lightweight conversion focuses on readable text and tables. Complex page layouts, columns, fonts, images and tracked changes may differ from Microsoft Word. Legacy DOC files are not supported.'),
        'excel-to-pdf' => array('title' => 'Excel to PDF', 'category' => 'Convert', 'icon' => '▦', 'description' => 'Preview spreadsheet sheets and create a PDF from the selected worksheet.', 'how' => 'Choose an XLSX, XLS or CSV file, select a sheet, then export the preview to PDF.', 'faq' => 'Values and basic tables are supported. Macros, charts, pivot tables, formulas requiring recalculation and advanced print areas may not match desktop Excel.'),
        'powerpoint-to-pdf' => array('title' => 'PowerPoint to PDF', 'category' => 'Convert', 'icon' => '▤', 'description' => 'Create a readable PDF from the text and common content in a PowerPoint presentation.', 'how' => 'Choose a PPTX file. Pixel Tools extracts slide text into printable pages for a quick browser conversion.', 'faq' => 'This lightweight conversion prioritizes slide text. Complex layouts, animations, transitions, embedded media and some images may not be reproduced exactly.'),
        'merge-pdf' => array('title' => 'Merge PDFs', 'category' => 'PDF', 'icon' => '⊕', 'description' => 'Join multiple PDF files into one document in the order you choose.', 'how' => 'Select two or more PDFs, arrange them in the desired order, and create one combined file.', 'faq' => 'Files are combined on your device. Password-protected or damaged PDFs may need to be unlocked or repaired first.'),
        'pdf-pages' => array('title' => 'Organize PDF pages', 'category' => 'PDF', 'icon' => '▤', 'description' => 'Reorder, rotate, crop, extract or remove pages from a PDF.', 'how' => 'Choose a PDF, select an action and page numbers, then download the updated document.', 'faq' => 'Page numbers use the numbering shown in the PDF file, starting at 1. Cropping changes the visible page area; it does not securely erase hidden content.'),
        'compress-pdf' => array('title' => 'Compress PDF', 'category' => 'PDF', 'icon' => '⇣', 'description' => 'Reduce PDF size with a browser-based image compression option.', 'how' => 'Choose a PDF and a compression quality. Review the trade-off before downloading.', 'faq' => 'Strong compression converts pages to images and can remove selectable text, links, forms and signatures. Keep the original and use this only when a smaller file matters more than editability.'),
        'pdf-to-images' => array('title' => 'PDF to JPG or PNG', 'category' => 'Convert', 'icon' => '▧', 'description' => 'Export PDF pages as JPG or PNG images and download them together in a ZIP file.', 'how' => 'Choose a PDF, select image format and resolution, then download a ZIP containing the rendered pages.', 'faq' => 'Each page is rendered in your browser. Higher resolution creates larger image files and uses more device memory.'),
        'pdf-to-word' => array('title' => 'PDF to Word', 'category' => 'Convert', 'icon' => 'W', 'description' => 'Extract selectable PDF text into an editable Word-compatible document.', 'how' => 'Choose a text-based PDF and download the extracted content as an editable document.', 'faq' => 'This is a text extraction tool. It does not recreate the original layout, columns, tables or scanned pages. Use OCR for scanned documents.'),
        'pdf-to-csv' => array('title' => 'PDF tables to CSV', 'category' => 'Convert', 'icon' => '▦', 'description' => 'Extract PDF text lines into a CSV file that can be opened in spreadsheet software.', 'how' => 'Choose a text-based PDF, review the extracted lines, and download a CSV for cleanup in Excel.', 'faq' => 'PDFs do not store tables like spreadsheets. Column alignment can vary; inspect the preview before using extracted data.'),
        'pdf-ocr' => array('title' => 'OCR scanned documents', 'category' => 'Scan & image', 'icon' => '⌕', 'description' => 'Recognize text in scanned PDF pages and download the result as a text file.', 'how' => 'Choose a scanned PDF and language, then start recognition. OCR runs on your device and may take time.', 'faq' => 'OCR accuracy depends on scan quality, orientation, handwriting and language. The language model is downloaded when OCR starts; your document itself is not uploaded.'),
        'pdf-stamp' => array('title' => 'Page numbers and watermark', 'category' => 'PDF', 'icon' => '✎', 'description' => 'Add page numbers, a watermark or simple header and footer text to a PDF.', 'how' => 'Choose a PDF, enter the text or numbering style, preview the result and download it.', 'faq' => 'Added text is visible in the saved PDF. This does not securely redact or remove existing content.'),
        'fill-sign-pdf' => array('title' => 'Fill and sign PDF', 'category' => 'PDF', 'icon' => '✓', 'description' => 'Add a visible signature image and typed text to a PDF page.', 'how' => 'Choose a PDF and signature image, select a page and placement, then save a signed copy.', 'faq' => 'This adds a visual signature mark. It is not a certificate-based digital signature or legal identity verification.'),
        'pdf-metadata' => array('title' => 'PDF details and privacy', 'category' => 'PDF', 'icon' => '◎', 'description' => 'View and clear common PDF metadata such as title, author and subject.', 'how' => 'Choose a PDF to view its metadata, then create a copy with the selected fields cleared.', 'faq' => 'Metadata removal does not remove text, comments, form contents, hidden layers or other information visible inside pages.'),
        'compare-pdf' => array('title' => 'Compare PDFs', 'category' => 'PDF', 'icon' => '⇄', 'description' => 'Compare two PDF versions visually and highlight pages that differ.', 'how' => 'Choose two PDFs. Matching page images are compared in your browser and differences are summarized.', 'faq' => 'Visual comparison detects rendered changes. It is not a legal review and may flag harmless differences in fonts or rendering.'),
        'scan-to-pdf' => array('title' => 'Scan to PDF', 'category' => 'Scan & image', 'icon' => '▣', 'description' => 'Turn phone photos or scanned pages into one PDF, with basic brightness and contrast controls.', 'how' => 'Add images from your device or use your phone camera, arrange pages and create the PDF.', 'faq' => 'Camera access is requested only when you choose to take a picture. You can also select existing files instead.'),
        'image-tools' => array('title' => 'Image converter and resizer', 'category' => 'Scan & image', 'icon' => '◫', 'description' => 'Convert common image formats and resize or compress pictures before sharing or printing.', 'how' => 'Choose an image, select JPG, PNG or WebP, set dimensions and quality, then download it.', 'faq' => 'Output formats depend on browser support. TIFF and HEIC conversion may not work in every browser or on every device.'),
        'csv-tools' => array('title' => 'CSV tools', 'category' => 'Office & data', 'icon' => '▦', 'description' => 'Combine CSV files, remove duplicate rows, or split a large CSV into smaller files.', 'how' => 'Choose the CSV action, upload one or more files, review the result and download it.', 'faq' => 'CSV files are processed locally. For combining files, the first row is treated as the header; check that the columns match.'),
        'document-zip' => array('title' => 'Create a ZIP file', 'category' => 'Office & data', 'icon' => '▱', 'description' => 'Bundle several documents into one ZIP archive in your browser.', 'how' => 'Select files, choose a ZIP name, and download the archive.', 'faq' => 'The selected files are packaged on your device. ZIP creation does not upload or store the documents.'),
        'print-layouts' => array('title' => 'Print layouts', 'category' => 'Print', 'icon' => '▧', 'description' => 'Arrange PDF pages as two-up, four-up or booklet-style sheets for printing.', 'how' => 'Choose a PDF, paper size and layout. Preview the page order before downloading.', 'faq' => 'Print layout changes page arrangement only. Check printer duplex and binding settings before printing a booklet.'),
        'document-makers' => array('title' => 'Business document maker', 'category' => 'Business', 'icon' => '▤', 'description' => 'Create clean quotations, invoices, purchase orders, delivery challans, service reports, letterheads, cards and labels.', 'how' => 'Select a template, enter your details and download a printable document. Data stays in the current browser session.', 'faq' => 'Templates are general-purpose and are not legal, tax or accounting advice. Review every amount and required business detail before sharing.'),
        'docx-to-text' => array('title' => 'Word to plain text', 'category' => 'Convert', 'icon' => '≡', 'description' => 'Extract readable text from a DOCX document and save it as a plain text file.', 'how' => 'Choose a DOCX document and download its extracted text.', 'faq' => 'Formatting, tables and embedded objects are omitted. Legacy DOC files are not supported.'),
    );
}

function ebpt_slug() {
    $slug = get_query_var('ebpt_tool');
    if (!$slug && get_query_var('ebpt_hub')) { return ''; }
    return sanitize_title((string)$slug);
}

function ebpt_is_request() {
    return (bool)(get_query_var('ebpt_hub') || get_query_var('ebpt_tool') || get_query_var('ebpt_sitemap'));
}

function ebpt_title_for_request() {
    $slug = ebpt_slug();
    $tools = ebpt_catalog();
    return ($slug && isset($tools[$slug]))
        ? $tools[$slug]['title'] . ' — Free Pixel Tools | Ech El Bee'
        : 'Pixel Tools (Free) — PDF and Document Tools | Ech El Bee';
}

add_action('init', function () {
    add_rewrite_rule('^pixel-tools/?$', 'index.php?ebpt_hub=1', 'top');
    add_rewrite_rule('^pixel-tools/sitemap\.xml$', 'index.php?ebpt_sitemap=1', 'top');
    add_rewrite_rule('^pixel-tools/([^/]+)/?$', 'index.php?ebpt_tool=$matches[1]', 'top');
    if (!get_option('ebpt_rewrite_ready_v2')) {
        flush_rewrite_rules(false);
        update_option('ebpt_rewrite_ready_v2', 1, false);
    }
}, 20);

add_filter('query_vars', function ($vars) {
    $vars[] = 'ebpt_hub';
    $vars[] = 'ebpt_tool';
    $vars[] = 'ebpt_sitemap';
    return $vars;
});

add_filter('pre_handle_404', function ($pre, $query) {
    if (!ebpt_is_request()) { return $pre; }
    $query->is_404 = false;
    status_header(200);
    return true;
}, 10, 2);

add_filter('redirect_canonical', function ($redirect) {
    return ebpt_is_request() ? false : $redirect;
});

add_filter('pre_get_document_title', function ($title) {
    return ebpt_is_request() ? ebpt_title_for_request() : $title;
});

add_action('wp_head', function () {
    if (!ebpt_is_request()) { return; }
    $slug = ebpt_slug();
    $tools = ebpt_catalog();
    $tool = $slug && isset($tools[$slug]) ? $tools[$slug] : null;
    $title = $tool ? $tool['title'] . ' — Free Pixel Tools | Ech El Bee' : 'Pixel Tools (Free) — PDF and Document Tools | Ech El Bee';
    $description = $tool ? $tool['description'] . ' Process files in your browser with Ech El Bee Pixel Tools.' : 'Free document, PDF, image and print tools from Ech El Bee. Work with files in your browser, with no account required.';
    $canonical = home_url('/pixel-tools/' . ($tool ? $slug . '/' : ''));
    if (!class_exists('WPSEO_Frontend') && !class_exists('RankMath') && !function_exists('aioseo')) {
        echo '<meta name="description" content="' . esc_attr($description) . '">' . "\n";
        echo '<link rel="canonical" href="' . esc_url($canonical) . '">' . "\n";
        echo '<meta property="og:title" content="' . esc_attr($title) . '">' . "\n";
        echo '<meta property="og:description" content="' . esc_attr($description) . '">' . "\n";
    }
    $schema = array(
        '@context' => 'https://schema.org',
        '@type' => 'WebApplication',
        'name' => $tool ? $tool['title'] . ' — Pixel Tools' : 'Pixel Tools (Free) by Ech El Bee',
        'url' => $canonical,
        'description' => $description,
        'applicationCategory' => 'UtilitiesApplication',
        'operatingSystem' => 'Any device with a modern web browser',
        'isAccessibleForFree' => true,
        'offers' => array('@type' => 'Offer', 'price' => '0', 'priceCurrency' => 'INR'),
        'provider' => array('@type' => 'Organization', 'name' => 'Ech El Bee Pixel 2 Paper', 'url' => home_url('/')),
    );
    echo '<script type="application/ld+json">' . wp_json_encode($schema, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE) . '</script>' . "\n";
}, 5);

add_filter('wpseo_title', function ($title) { return ebpt_is_request() ? ebpt_title_for_request() : $title; });
add_filter('wpseo_canonical', function ($url) {
    if (!ebpt_is_request() || get_query_var('ebpt_sitemap')) { return $url; }
    $slug = ebpt_slug();
    return home_url('/pixel-tools/' . ($slug ? $slug . '/' : ''));
});
add_filter('wpseo_metadesc', function ($description) {
    if (!ebpt_is_request()) { return $description; }
    $slug = ebpt_slug(); $tools = ebpt_catalog();
    return isset($tools[$slug]) ? $tools[$slug]['description'] : 'Free document, PDF, image and print tools from Ech El Bee. Work with files in your browser, with no account required.';
});
add_filter('rank_math/frontend/title', function ($title) { return ebpt_is_request() ? ebpt_title_for_request() : $title; });
add_filter('rank_math/frontend/canonical', function ($url) {
    if (!ebpt_is_request() || get_query_var('ebpt_sitemap')) { return $url; }
    $slug = ebpt_slug();
    return home_url('/pixel-tools/' . ($slug ? $slug . '/' : ''));
});
add_filter('rank_math/frontend/description', function ($description) {
    if (!ebpt_is_request()) { return $description; }
    $slug = ebpt_slug(); $tools = ebpt_catalog();
    return isset($tools[$slug]) ? $tools[$slug]['description'] : 'Free document, PDF, image and print tools from Ech El Bee. Work with files in your browser, with no account required.';
});

add_action('wp_footer', function () {
    if (is_admin()) { return; }
    $url = esc_url(home_url('/pixel-tools/'));
    echo '<script>(function(){var list=document.querySelector(".site-nav .nav-links");if(!list||list.querySelector("a[href*=\"/pixel-tools/\"]"))return;var item=document.createElement("li"),link=document.createElement("a");item.className="menu-item menu-item-eb-pixel-tools";link.href="' . $url . '";link.textContent="Pixel Tools (Free)";item.appendChild(link);list.appendChild(item);}());</script>' . "\n";
}, 99);

add_filter('robots_txt', function ($output) {
    $line = 'Sitemap: ' . home_url('/pixel-tools/sitemap.xml');
    return strpos($output, '/pixel-tools/sitemap.xml') === false ? rtrim($output) . "\n" . $line . "\n" : $output;
});

add_action('template_redirect', function () {
    if (!ebpt_is_request()) { return; }
    $tools = ebpt_catalog();
    $slug = ebpt_slug();
    if (get_query_var('ebpt_sitemap')) {
        nocache_headers();
        header('Content-Type: application/xml; charset=utf-8');
        $urls = array('' => home_url('/pixel-tools/'));
        foreach ($tools as $id => $item) { $urls[$id] = home_url('/pixel-tools/' . $id . '/'); }
        echo '<?xml version="1.0" encoding="UTF-8"?>' . "\n" . '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">';
        foreach ($urls as $path => $url) {
            echo '<url><loc>' . esc_url($url) . '</loc></url>';
        }
        echo '</urlset>';
        exit;
    }
    if ($slug && !isset($tools[$slug])) {
        status_header(404);
        nocache_headers();
        get_header();
        echo '<main class="ebpt"><div class="ebpt-wrap"><p class="ebpt-kicker">Pixel Tools (Free)</p><h1>That tool page is not available</h1><p>Browse the free document tools or return to the website.</p><a class="ebpt-button" href="' . esc_url(home_url('/pixel-tools/')) . '">Browse Pixel Tools</a></div></main>';
        get_footer();
        exit;
    }
    wp_enqueue_style('ebpt-pixel-tools', plugin_dir_url(__FILE__) . 'pixel-tools/pixel-tools.css', array(), '1.1.2');
    wp_enqueue_script('ebpt-pixel-tools', plugin_dir_url(__FILE__) . 'pixel-tools/pixel-tools.js', array(), '1.1.2', true);
    wp_add_inline_script('ebpt-pixel-tools', 'window.EBPixelToolsData=' . wp_json_encode(array('tools' => $tools, 'active' => $slug, 'home' => home_url('/'), 'base' => home_url('/pixel-tools/'))) . ';', 'before');
    get_header();
    ebpt_render_page($slug, $tools);
    get_footer();
    exit;
}, 1);

function ebpt_render_page($slug, $tools) {
    $tool = isset($tools[$slug]) ? $tools[$slug] : null;
    $groups = array();
    foreach ($tools as $id => $item) { $groups[$item['category']][$id] = $item; }
    echo '<main class="ebpt"><div class="ebpt-wrap">';
    echo '<nav class="ebpt-breadcrumb" aria-label="Breadcrumb"><a href="' . esc_url(home_url('/')) . '">Home</a><span>›</span><a href="' . esc_url(home_url('/pixel-tools/')) . '">Pixel Tools (Free)</a>';
    if ($tool) { echo '<span>›</span><span aria-current="page">' . esc_html($tool['title']) . '</span>'; }
    echo '</nav>';
    echo '<section class="ebpt-hero"><div><p class="ebpt-kicker">ECH EL BEE · PIXEL 2 PAPER</p><h1>' . ($tool ? esc_html($tool['title']) : 'Pixel Tools <span>(Free)</span>') . '</h1><p>' . ($tool ? esc_html($tool['description']) : 'Practical document, PDF, image and print tools for everyday work. No account needed.') . '</p><div class="ebpt-trust"><span>✓ Files stay on your device</span><span>✓ No account required</span><span>✓ Works on phone and computer</span></div></div><div class="ebpt-hero-mark" aria-hidden="true">EB<span>PIXEL<br>TOOLS</span></div></section>';
    echo '<aside class="ebpt-privacy"><strong>Privacy first</strong><span>Files are processed in your browser and are not uploaded to Ech El Bee. Tool libraries load from public content-delivery networks. Use a trusted device for confidential files.</span></aside>';
    if ($tool) {
        echo '<section class="ebpt-workspace" id="ebpt-workspace" data-tool="' . esc_attr($slug) . '"><div class="ebpt-section-head"><div><p class="ebpt-kicker">FREE ONLINE TOOL</p><h2>Use ' . esc_html($tool['title']) . '</h2></div><a class="ebpt-back" href="' . esc_url(home_url('/pixel-tools/')) . '">All tools</a></div><p class="ebpt-how"><strong>How it works:</strong> ' . esc_html($tool['how']) . '</p><div class="ebpt-toolbox" id="ebpt-toolbox"><div class="ebpt-loading">Preparing your private workspace…</div></div><p class="ebpt-limit">For smooth processing, files up to 50 MB are supported. Large files can use substantial device memory.</p></section>';
        echo '<section class="ebpt-info"><h2>About ' . esc_html($tool['title']) . '</h2><p>' . esc_html($tool['description']) . '</p><h3>How to use it</h3><p>' . esc_html($tool['how']) . '</p><h3>Before you download</h3><p>' . esc_html($tool['faq']) . '</p><p>Keep an untouched copy of important documents. Open the downloaded file on your device and check the pages, text, totals and print layout before sharing or submitting it.</p></section>';
        echo '<section class="ebpt-related"><h2>Related tools</h2><div class="ebpt-related-links">';
        $shown = 0;
        foreach ($tools as $related_id => $related) {
            if ($related_id === $slug || $related['category'] !== $tool['category'] || $shown >= 4) { continue; }
            echo '<a href="' . esc_url(home_url('/pixel-tools/' . $related_id . '/')) . '">' . esc_html($related['title']) . ' <span aria-hidden="true">↗</span></a>';
            $shown++;
        }
        if (!$shown) {
            foreach ($tools as $related_id => $related) {
                if ($related_id === $slug || $shown >= 4) { continue; }
                echo '<a href="' . esc_url(home_url('/pixel-tools/' . $related_id . '/')) . '">' . esc_html($related['title']) . ' <span aria-hidden="true">↗</span></a>';
                $shown++;
            }
        }
        echo '</div></section><section class="ebpt-business"><div><p class="ebpt-kicker">ECH EL BEE · JAIPUR</p><h2>Need help with office printing or IT?</h2><p>Explore Ech El Bee’s printer, MFD, networking and IT support for Jaipur businesses.</p></div><a class="ebpt-button" href="' . esc_url(home_url('/#service-call')) . '">Request service</a></section>';
    } else {
        echo '<section class="ebpt-section-head ebpt-hub-heading"><div><p class="ebpt-kicker">DOCUMENT WORKSPACE</p><h2>Choose a tool</h2><p>Search or browse the categories. Your files remain in the browser while the tool runs.</p></div><label class="ebpt-search"><span class="screen-reader-text">Search tools</span><input type="search" id="ebpt-search" placeholder="Search document tools…"><span aria-hidden="true">⌕</span></label></section>';
        echo '<div class="ebpt-filter" role="group" aria-label="Filter tools"><button class="is-active" data-category="All">All tools</button>';
        foreach (array_keys($groups) as $category) { echo '<button data-category="' . esc_attr($category) . '">' . esc_html($category) . '</button>'; }
        echo '</div><div class="ebpt-grid" id="ebpt-grid">';
        foreach ($tools as $id => $item) { echo '<a class="ebpt-card" data-tool-card data-category="' . esc_attr($item['category']) . '" href="' . esc_url(home_url('/pixel-tools/' . $id . '/')) . '"><span class="ebpt-card-icon" aria-hidden="true">' . esc_html($item['icon']) . '</span><span class="ebpt-card-copy"><strong>' . esc_html($item['title']) . '</strong><small>' . esc_html($item['description']) . '</small></span><span class="ebpt-card-go" aria-hidden="true">↗</span></a>'; }
        echo '</div>';
        echo '<section class="ebpt-business"><div><p class="ebpt-kicker">FOR JAIPUR BUSINESSES</p><h2>Need reliable printing or IT support?</h2><p>Pixel Tools helps with everyday documents. Ech El Bee also supports office printers, MFDs, networking and IT infrastructure in Jaipur.</p></div><div class="ebpt-business-links"><a class="ebpt-button" href="' . esc_url(home_url('/#service-call')) . '">Request service</a><a class="ebpt-button ebpt-button-light" href="' . esc_url(home_url('/#get-started')) . '">Explore business solutions</a></div></section>';
        echo '<section class="ebpt-faq"><h2>Using Pixel Tools</h2><details><summary>Are these tools free?</summary><p>Yes. There is no account or payment required to use the listed tools.</p></details><details><summary>Are my documents uploaded?</summary><p>Document processing happens in your browser. Pixel Tools does not send the selected document files to Ech El Bee. Some tools download processing libraries from public content-delivery networks.</p></details><details><summary>Will every conversion preserve the exact original formatting?</summary><p>No. Complex Office layouts, spreadsheets and scanned pages may change during browser conversion. Review the preview and keep your original document.</p></details></section>';
    }
    echo '<footer class="ebpt-footer"><span>ECH EL BEE PIXEL 2 PAPER</span><span>Free document tools · Jaipur, Rajasthan</span><a href="mailto:support@echelbee.in">Contact support</a></footer></div></main>';
}
