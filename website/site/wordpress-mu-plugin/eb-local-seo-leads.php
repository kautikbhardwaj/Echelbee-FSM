<?php
/**
 * Plugin Name: Ech El Bee Local SEO and Lead Pages
 * Description: Jaipur service landing pages, local business structured data and an XML sitemap.
 * Version: 1.0.0
 */

if (!defined('ABSPATH')) { exit; }

function ebls_pages() {
    return array(
        'ricoh-printer-dealer' => array(
            'title' => 'Ricoh Printer & MFD Dealer in Jaipur | Ech El Bee',
            'description' => 'Compare Ricoh printers and multifunction devices for your Jaipur office. Ask Ech El Bee about models, installation, rental and AMC support.',
            'h1' => 'Ricoh Printers & MFDs for Jaipur Businesses',
            'intro' => 'Choose office printing equipment around your monthly volume, colour needs, departments and available space. Ech El Bee helps Jaipur businesses compare Ricoh printers and multifunction devices, plan installation and discuss ongoing support.',
            'service' => 'Ricoh office printers and multifunction devices',
            'sections' => array(
                array('Choosing a printer for your office', 'Start with the number of users, expected monthly pages, A4 or A3 requirements, colour versus black-and-white use, scanning workflow and network setup. Sharing these details helps us recommend a suitable shortlist instead of guessing from a model name.'),
                array('Purchase, rental and support', 'Ask about available purchase or rental options, installation requirements, consumables and service coverage for your location. We can also discuss an AMC after reviewing the machine, usage and support needs.'),
                array('What to include in an enquiry', 'Tell us your organisation name, Jaipur area, approximate monthly print volume, preferred colour capability and whether you need a new device, replacement or rental. We will use that information to follow up with relevant options.')
            ),
            'faqs' => array(
                array('Which Ricoh printer should my office choose?', 'It depends on print volume, paper size, colour use, finishing and scanning needs. Share those requirements and we can help compare suitable options.'),
                array('Can I ask about printer rental in Jaipur?', 'Yes. Include your location, expected usage and preferred device type in the enquiry so the team can discuss currently available options.'),
                array('Can you install and support the printer?', 'Installation and ongoing service can be discussed with the equipment enquiry. Share the delivery location and any network or user setup requirements.')
            )
        ),
        'printer-amc' => array(
            'title' => 'Printer AMC in Jaipur | Office Printer Maintenance | Ech El Bee',
            'description' => 'Discuss printer AMC and maintenance for Jaipur offices. Share your machine make, model, serial number, location and usage for a relevant service review.',
            'h1' => 'Printer AMC & Maintenance for Jaipur Offices',
            'intro' => 'A useful printer maintenance plan starts with the equipment and its real workload. Ech El Bee can review your Jaipur office printer or MFD, service history, print volume and support expectations before discussing AMC coverage.',
            'service' => 'Printer annual maintenance and service coverage',
            'sections' => array(
                array('Review the machines and workload', 'List each printer or MFD with its make, model, serial number, location and approximate monthly counter. Note which devices are business-critical and whether the team needs colour, A3, scanning or multiple branch coverage.'),
                array('Understand coverage before agreeing', 'Ask what preventive visits, breakdown support, parts, consumables, response process and exclusions apply to the proposed plan. Coverage varies by machine condition and agreed scope, so confirm the details in writing.'),
                array('Request an AMC review', 'Send the machine list and service location through the service request form. If you only need a repair today, use the service call form and describe the issue and any error message.')
            ),
            'faqs' => array(
                array('What information is needed for a printer AMC quote?', 'Share the organisation and location, machine make and model, serial number, current counter if available, monthly usage and the coverage you expect.'),
                array('Can one AMC cover multiple machines?', 'Coverage can be discussed for an organisation or selected machines. Provide a machine list so the proposed scope is clear.'),
                array('Does an AMC always include consumables and parts?', 'Not necessarily. Included parts, consumables, visit limits and exclusions depend on the written plan. Confirm those items before accepting a quote.')
            )
        ),
        'printer-service-jaipur' => array(
            'title' => 'Printer Repair & Service Call in Jaipur | Ech El Bee',
            'description' => 'Request printer or copier repair in Jaipur. Submit your machine details, location, contact number and issue to Ech El Bee for follow-up.',
            'h1' => 'Printer & Copier Service Calls in Jaipur',
            'intro' => 'When an office printer or copier stops working, clear machine and issue details help the service team prepare. Ech El Bee accepts service requests for Jaipur businesses; submit the serial number if available, the exact location and a short description of the problem.',
            'service' => 'Printer and copier repair service calls',
            'sections' => array(
                array('Details that help us respond', 'Include the make, model and serial number, organisation, branch or floor, contact person, a reachable phone number and the exact symptom. Mention any displayed error code, paper size, affected function and when the issue started.'),
                array('Before submitting the service call', 'If safe, check that the machine has power and paper and note whether the issue affects printing, copying, scanning or connectivity. Do not open panels or attempt electrical repairs.'),
                array('Submit a service request', 'Use the service call form to send the machine, contact and issue details. For an urgent discussion, call the office on +91 78910 10104 during business hours.')
            ),
            'faqs' => array(
                array('Can I request service without knowing the model?', 'Yes. Share the machine make, serial number or a clear photo of its identification label if you have it. The team can follow up for missing details.'),
                array('What should I write in the issue description?', 'Describe what you were doing, what happened, any error shown and whether printing, copying, scanning or all functions are affected.'),
                array('Do you service printers across Jaipur?', 'Submit the exact Jaipur area or branch address so the team can confirm service availability and next steps for that location.')
            )
        ),
        'office-printer-rental-jaipur' => array(
            'title' => 'Office Printer Rental in Jaipur | Ech El Bee Pixel 2 Paper',
            'description' => 'Explore office printer and MFD rental options in Jaipur. Share your usage, paper size, colour needs and location to request a tailored discussion.',
            'h1' => 'Office Printer & MFD Rental in Jaipur',
            'intro' => 'Printer rental can suit an office that wants to avoid a large upfront purchase or needs equipment for a defined workload. The right option depends on monthly volume, A3 or A4 paper, colour requirements, contract duration and the support included.',
            'service' => 'Office printer and multifunction device rental',
            'sections' => array(
                array('Estimate the monthly workload', 'Share approximate black-and-white and colour pages per month, busiest periods, number of users, paper sizes, scanning needs and finishing requirements. Accurate usage helps compare equipment and running-cost assumptions.'),
                array('Compare the full rental scope', 'Confirm the rental duration, included service, consumables, page allowances, excess-page rates, installation, network setup and return terms. Request the commercial terms in writing before making a decision.'),
                array('Get a relevant discussion', 'Tell us your Jaipur area, expected monthly volume and whether you need an A3 MFD, A4 printer or colour device. The team can discuss options currently available for your requirements.')
            ),
            'faqs' => array(
                array('What details should I share for a rental enquiry?', 'Share your location, print volume, colour and paper-size requirements, number of users, scanning needs and preferred rental period.'),
                array('Is service included in printer rental?', 'The service scope depends on the rental proposal. Confirm visits, parts, consumables, page limits and excess charges in the written offer.'),
                array('Can I rent an A3 multifunction device?', 'Tell us that you need A3 printing, copying or scanning and your expected workload. The team can check suitable availability.')
            )
        ),
        'it-support-jaipur' => array(
            'title' => 'Business IT Support & Office Networking in Jaipur | Ech El Bee',
            'description' => 'Discuss office networking, IT infrastructure and business technology support in Jaipur. Describe your site, users and project requirements.',
            'h1' => 'Business IT Support & Office Networking in Jaipur',
            'intro' => 'Reliable office technology depends on the network, devices and support working together. Ech El Bee helps Jaipur businesses discuss IT infrastructure requirements, office networking and printer integration based on their site and users.',
            'service' => 'Business IT infrastructure and office networking',
            'sections' => array(
                array('Plan around the site and users', 'Describe the office size, number of users, floors or branches, internet connection, current equipment and the problems to solve. For a new setup, include the expected opening date and any existing cabling or network diagram.'),
                array('Printer and network integration', 'Share how staff print and scan today, where devices are located and which teams need access. This helps identify practical placement, connectivity and workflow questions for the project discussion.'),
                array('Start an IT requirement discussion', 'Use the contact form to outline your requirement and Jaipur location. Add a preferred callback time and a phone number so the team can follow up.')
            ),
            'faqs' => array(
                array('Can I enquire about office networking for a new site?', 'Yes. Share the site location, approximate number of users, floors, target date and any known cabling or connectivity needs.'),
                array('Can printer setup be included in an office IT project?', 'Include printer models, locations and user requirements in your enquiry so the scope can be discussed with the network setup.'),
                array('What should I include in an IT support request?', 'Describe the affected devices or network, the number of users affected, when the issue began and any relevant error message. Do not share passwords in the form.')
            )
        ),
    );
}

add_action('init', function () {
    add_rewrite_rule('^jaipur/(ricoh-printer-dealer|printer-amc|printer-service-jaipur|office-printer-rental-jaipur|it-support-jaipur)/?$', 'index.php?ebls_page=$matches[1]', 'top');
    add_rewrite_rule('^jaipur/sitemap\.xml$', 'index.php?ebls_sitemap=1', 'top');
    if (!get_option('ebls_rewrites_ready_v1')) {
        flush_rewrite_rules(false);
        update_option('ebls_rewrites_ready_v1', 1, false);
    }
}, 21);

add_filter('query_vars', function ($vars) {
    $vars[] = 'ebls_page';
    $vars[] = 'ebls_sitemap';
    return $vars;
});

function ebls_current_page() {
    $slug = sanitize_title((string)get_query_var('ebls_page'));
    $pages = ebls_pages();
    return isset($pages[$slug]) ? $pages[$slug] : null;
}

add_filter('pre_handle_404', function ($pre, $query) {
    if (get_query_var('ebls_sitemap') || ebls_current_page()) {
        $query->is_404 = false;
        status_header(200);
        return true;
    }
    return $pre;
}, 10, 2);

add_filter('redirect_canonical', function ($redirect) {
    return (ebls_current_page() || get_query_var('ebls_sitemap')) ? false : $redirect;
});

function ebls_page_title() {
    $page = ebls_current_page();
    return $page ? $page['title'] : 'Jaipur Business Printer & IT Services | Ech El Bee';
}

add_filter('pre_get_document_title', function ($title) {
    return ebls_current_page() ? ebls_page_title() : $title;
});
add_filter('wpseo_title', function ($title) { return ebls_current_page() ? ebls_page_title() : $title; });
add_filter('rank_math/frontend/title', function ($title) { return ebls_current_page() ? ebls_page_title() : $title; });
add_filter('wpseo_canonical', function ($url) {
    return ebls_current_page() ? home_url('/jaipur/' . sanitize_title((string)get_query_var('ebls_page')) . '/') : $url;
});
add_filter('rank_math/frontend/canonical', function ($url) {
    return ebls_current_page() ? home_url('/jaipur/' . sanitize_title((string)get_query_var('ebls_page')) . '/') : $url;
});
add_filter('wpseo_metadesc', function ($description) {
    $page = ebls_current_page(); return $page ? $page['description'] : $description;
});
add_filter('rank_math/frontend/description', function ($description) {
    $page = ebls_current_page(); return $page ? $page['description'] : $description;
});
add_filter('the_content', function ($content) {
    if (!is_front_page() || is_admin() || strpos($content, 'ebls-service-links') !== false) { return $content; }
    $links = '<section class="ebls-service-links" aria-labelledby="ebls-service-links-title" style="margin:36px auto;padding:24px;max-width:1100px;border:1px solid #e5e1dc;border-radius:14px"><h2 id="ebls-service-links-title">Printing and IT services for Jaipur businesses</h2><p>Choose the requirement you want to discuss with Ech El Bee.</p><ul style="display:flex;flex-wrap:wrap;gap:12px 28px">';
    foreach (ebls_pages() as $slug => $page) {
        $links .= '<li><a href="' . esc_url(home_url('/jaipur/' . $slug . '/')) . '">' . esc_html($page['h1']) . '</a></li>';
    }
    return $content . $links . '</ul></section>';
}, 30);

add_action('wp_head', function () {
    $page = ebls_current_page();
    $url = $page ? home_url('/jaipur/' . sanitize_title((string)get_query_var('ebls_page')) . '/') : '';
    if ($page && !class_exists('WPSEO_Frontend') && !class_exists('RankMath') && !function_exists('aioseo')) {
        echo '<meta name="description" content="' . esc_attr($page['description']) . '">' . "\n";
        echo '<link rel="canonical" href="' . esc_url($url) . '">' . "\n";
        echo '<meta property="og:type" content="website">' . "\n";
        echo '<meta property="og:title" content="' . esc_attr($page['title']) . '">' . "\n";
        echo '<meta property="og:description" content="' . esc_attr($page['description']) . '">' . "\n";
        echo '<meta property="og:url" content="' . esc_url($url) . '">' . "\n";
    }
    $business = array(
        '@type' => 'LocalBusiness', '@id' => home_url('/#business'), 'name' => 'ECH EL BEE PIXEL 2 PAPER',
        'url' => home_url('/'), 'telephone' => '+91-78910-10104', 'image' => home_url('/wp-content/themes/echelbee-theme/assets/echelbee-logo.jpg'),
        'address' => array('@type' => 'PostalAddress', 'streetAddress' => '299 (Basement) Mandir Marg, Mahaveer Nagar, Durgapura', 'addressLocality' => 'Jaipur', 'addressRegion' => 'Rajasthan', 'postalCode' => '302018', 'addressCountry' => 'IN'),
        'areaServed' => array(array('@type' => 'City', 'name' => 'Jaipur'), array('@type' => 'AdministrativeArea', 'name' => 'Rajasthan')),
        'hasOfferCatalog' => array('@type' => 'OfferCatalog', 'name' => 'Business printing and IT services', 'itemListElement' => array_map(function ($item) {
            return array('@type' => 'OfferCatalog', 'name' => $item['service']);
        }, ebls_pages()))
    );
    $entities = array($business);
    if ($page) {
        $entities = array_merge($entities, array(
            array('@type' => 'Service', 'name' => $page['service'], 'serviceType' => $page['service'], 'description' => $page['description'], 'provider' => array('@id' => home_url('/#business')), 'areaServed' => array('@type' => 'City', 'name' => 'Jaipur'), 'url' => $url),
            array('@type' => 'BreadcrumbList', 'itemListElement' => array(
                array('@type' => 'ListItem', 'position' => 1, 'name' => 'Home', 'item' => home_url('/')),
                array('@type' => 'ListItem', 'position' => 2, 'name' => 'Jaipur services', 'item' => home_url('/#services')),
                array('@type' => 'ListItem', 'position' => 3, 'name' => $page['h1'], 'item' => $url)
            )),
            array('@type' => 'FAQPage', 'mainEntity' => array_map(function ($faq) {
                return array('@type' => 'Question', 'name' => $faq[0], 'acceptedAnswer' => array('@type' => 'Answer', 'text' => $faq[1]));
            }, $page['faqs']))
        ));
    }
    $graph = array('@context' => 'https://schema.org', '@graph' => $entities);
    echo '<script type="application/ld+json">' . wp_json_encode($graph, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE) . '</script>' . "\n";
}, 6);

add_filter('robots_txt', function ($output) {
    $line = 'Sitemap: ' . home_url('/jaipur/sitemap.xml');
    return strpos($output, $line) === false ? rtrim($output) . "\n" . $line . "\n" : $output;
});

add_action('template_redirect', function () {
    if (get_query_var('ebls_sitemap')) {
        nocache_headers();
        header('Content-Type: application/xml; charset=utf-8');
        echo '<?xml version="1.0" encoding="UTF-8"?>' . "\n" . '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">';
        foreach (ebls_pages() as $slug => $page) {
            echo '<url><loc>' . esc_url(home_url('/jaipur/' . $slug . '/')) . '</loc></url>';
        }
        echo '</urlset>';
        exit;
    }
    $page = ebls_current_page();
    if (!$page) { return; }
    nocache_headers();
    get_header();
    echo '<main class="ebls-page"><style>.ebls-page{max-width:1080px;margin:0 auto;padding:36px 22px 64px;color:#252a2e}.ebls-crumb{font-size:14px;margin:0 0 24px}.ebls-crumb a,.ebls-links a{color:#a84f27}.ebls-hero{background:#f5f6f8;border-radius:18px;padding:clamp(24px,5vw,56px);margin-bottom:28px}.ebls-hero h1{font-size:clamp(30px,5vw,48px);line-height:1.12;margin:8px 0 16px}.ebls-hero p{font-size:18px;line-height:1.65;max-width:780px}.ebls-actions{display:flex;flex-wrap:wrap;gap:12px;margin-top:24px}.ebls-btn{display:inline-flex;padding:13px 20px;border-radius:8px;background:#b8572a;color:#fff!important;font-weight:700;text-decoration:none}.ebls-btn-alt{background:#252a2e}.ebls-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(245px,1fr));gap:18px}.ebls-card,.ebls-faq{border:1px solid #e4e1dc;border-radius:12px;padding:22px;background:#fff}.ebls-card h2,.ebls-faq h2{font-size:23px;margin:0 0 10px}.ebls-card p,.ebls-faq p{line-height:1.65}.ebls-faq{margin-top:26px}.ebls-faq details{border-top:1px solid #e8e5e0;padding:15px 0}.ebls-faq summary{font-weight:700;cursor:pointer}.ebls-footer-cta{margin-top:28px;padding:25px;border-radius:14px;background:#292d30;color:#fff}.ebls-links{display:flex;gap:16px;flex-wrap:wrap;margin-top:12px}.ebls-links a{font-weight:700}@media(max-width:600px){.ebls-page{padding:24px 16px 44px}.ebls-hero p{font-size:16px}}</style>';
    echo '<nav class="ebls-crumb" aria-label="Breadcrumb"><a href="' . esc_url(home_url('/')) . '">Home</a> › <a href="' . esc_url(home_url('/#services')) . '">Services</a> › ' . esc_html($page['h1']) . '</nav>';
    echo '<section class="ebls-hero"><p><strong>ECH EL BEE · JAIPUR</strong></p><h1>' . esc_html($page['h1']) . '</h1><p>' . esc_html($page['intro']) . '</p><div class="ebls-actions"><a class="ebls-btn" href="' . esc_url(home_url('/#contact')) . '">Request a quote / callback</a><a class="ebls-btn ebls-btn-alt" href="' . esc_url(home_url('/#service-call')) . '">Submit a service request</a><a class="ebls-btn ebls-btn-alt" href="tel:+917891010104">Call +91 78910 10104</a></div></section>';
    echo '<section class="ebls-grid" aria-label="Service information">';
    foreach ($page['sections'] as $section) {
        echo '<article class="ebls-card"><h2>' . esc_html($section[0]) . '</h2><p>' . esc_html($section[1]) . '</p></article>';
    }
    echo '</section><section class="ebls-faq"><h2>Frequently asked questions</h2>';
    foreach ($page['faqs'] as $faq) {
        echo '<details><summary>' . esc_html($faq[0]) . '</summary><p>' . esc_html($faq[1]) . '</p></details>';
    }
    echo '</section><section class="ebls-footer-cta"><h2>Talk to Ech El Bee about your Jaipur requirement</h2><p>Share your location, machine or project details and a reachable phone number. We will follow up to discuss next steps.</p><div class="ebls-actions"><a class="ebls-btn" href="' . esc_url(home_url('/#contact')) . '">Request a callback</a><a class="ebls-btn ebls-btn-alt" href="tel:+917891010104">Call the office</a></div><div class="ebls-links">';
    foreach (ebls_pages() as $slug => $item) {
        if ($item['h1'] === $page['h1']) { continue; }
        echo '<a href="' . esc_url(home_url('/jaipur/' . $slug . '/')) . '">' . esc_html($item['service']) . '</a>';
    }
    echo '</div></section></main>';
    get_footer();
    exit;
}, 1);
