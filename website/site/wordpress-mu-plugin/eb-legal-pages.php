<?php
/**
 * Plugin Name: Ech El Bee Privacy and Terms Pages
 * Description: Publishes the site's privacy policy and terms pages for visitors and Google OAuth branding.
 * Version: 1.0.0
 */

if (!defined('ABSPATH')) { exit; }

function eblegal_page_definitions() {
    return array(
        'privacy-policy' => array(
            'title' => 'Privacy Policy',
            'content' => <<<'HTML'
<p><strong>Effective date: 6 December 2026</strong></p>
<p>Ech El Bee Pixel 2 Paper (“Ech El Bee”, “we”, “us”) operates <a href="https://echelbee.in/">echelbee.in</a> and related website features. This policy explains what information is handled through the public website, Pixel Tools (Free), and the optional Google reporting connection in the administrator portal.</p>

<h2>Information you provide</h2>
<p>If you send a service request, we receive the organization and contact details, machine information, location and issue details that you enter. If you use the general contact form, we receive the name, email address, optional phone number and message you submit. These details are sent to Ech El Bee so we can respond and provide the requested service. Do not include passwords, payment-card details or other sensitive information in a website form.</p>

<h2>Website analytics and cookies</h2>
<p>Essential site functions may use necessary cookies. First-party visitor and marketing measurements are recorded only after the visitor grants analytics consent through the cookie controls. When enabled, our site may record a random visitor identifier, page path, referring website host, device/browser category, campaign tags and event time. We do not store a raw IP address, precise location or full browser user-agent in these first-party marketing records. Rejecting analytics cookies prevents this optional first-party measurement.</p>
<p>Google Analytics may also provide aggregate website reports according to the site's configured consent and analytics settings. Google explains its own data handling in its <a href="https://policies.google.com/privacy" target="_blank" rel="noopener noreferrer">Privacy Policy</a>.</p>

<h2>Optional Google Analytics and Search Console reporting</h2>
<p>An authorized administrator may connect a Google account to display aggregate Google Analytics 4 and Search Console performance in the administrator portal. The connection requests read-only access to Google Analytics and Search Console. It does not request Gmail, Google Drive, Calendar or Contacts access. The portal displays summary metrics such as users, sessions, page views, search clicks, impressions, click-through rate and average search position.</p>
<p>The server stores the OAuth refresh credential in encrypted form and temporarily caches aggregate report results for up to 20 minutes to serve the dashboard. Google reporting data is used to provide this dashboard, is not sold, and is not used to serve advertising or train general-purpose AI models. Google API data is handled in accordance with the <a href="https://developers.google.com/terms/api-services-user-data-policy" target="_blank" rel="noopener noreferrer">Google API Services User Data Policy</a>.</p>
<p>The administrator who authorized the connection can revoke it from their Google Account's third-party connections. Google access then stops when the revocation takes effect. Google may retain or process information under Google's own policies.</p>

<h2>Pixel Tools (Free)</h2>
<p>Pixel Tools are browser-based document utilities. The selected document is processed in the browser by the tool and is not uploaded to Ech El Bee by the tool itself. Some tools load public software libraries or language models from content delivery networks; those providers may receive ordinary connection information when your browser requests those resources. Tool capabilities and output limitations are described beside each tool. Keep the original document and review the generated file before relying on it.</p>

<h2>How information is used and shared</h2>
<p>We use submitted contact and service details to reply, assess requests and deliver service; use consented analytics to understand site reach and enquiries; and use authorized Google reports to understand aggregate search and website performance. We may rely on hosting, email delivery, website security, analytics and software-delivery providers to operate these services. We do not sell personal information. We disclose information when required by law or when reasonably necessary to protect the site, people or our rights.</p>

<h2>Retention and security</h2>
<p>We retain information for as long as needed for the purpose for which it was collected, to provide service, meet legal or accounting obligations, resolve disputes and protect our systems. Google Analytics retention is also affected by the settings in the relevant Google property. We use reasonable technical and organizational safeguards, but no internet transmission or storage system can be guaranteed completely secure.</p>

<h2>Your choices and contact</h2>
<p>You can reject or change optional analytics-cookie consent using the site's cookie controls. You can revoke the Google reporting connection from your Google Account. For questions about this policy or a request concerning information submitted through this site, contact <a href="mailto:support@echelbee.in">support@echelbee.in</a> or call <a href="tel:+917891010104">+91 78910 10104</a>.</p>

<h2>Business contact</h2>
<p>ECH EL BEE PIXEL 2 PAPER<br>299 (Basement) Mandir Marg, Mahaveer Nagar, Durgapura, Jaipur – 302018, Rajasthan, India<br><a href="https://echelbee.in/">https://echelbee.in/</a></p>

<h2>Changes to this policy</h2>
<p>We may update this policy when our website, services or legal obligations change. The current version and its effective date will be published on this page.</p>
HTML
        ),
        'terms-of-service' => array(
            'title' => 'Terms of Service',
            'content' => <<<'HTML'
<p><strong>Effective date: 6 December 2026</strong></p>
<p>These terms apply to your use of <a href="https://echelbee.in/">echelbee.in</a>, its public enquiry and service-request forms, Pixel Tools (Free), and information presented about Ech El Bee Pixel 2 Paper. By using these features, you agree to these terms. If you do not agree, please do not use the relevant feature.</p>

<h2>Website information and enquiries</h2>
<p>Website content describes products and services for general information. Specifications, availability, pricing, delivery, service scope and timelines must be confirmed with Ech El Bee and may depend on the final quotation or written agreement. Sending an enquiry or service request does not itself create a purchase, service contract or guaranteed appointment. Please provide accurate contact and machine details so we can respond.</p>

<h2>Pixel Tools (Free)</h2>
<p>Pixel Tools are provided at no charge for general convenience. They are browser-based and may have limitations in layout fidelity, OCR accuracy, file compatibility, compression quality or output completeness. You are responsible for having the rights to use the files you select, checking the result, keeping a backup of the original and deciding whether the output is suitable for your purpose. Do not use a tool as a substitute for professional legal, tax, accounting, security or records-management advice.</p>

<h2>Acceptable use</h2>
<p>You must not use the site to break the law, infringe another person's rights, distribute harmful code, interfere with the service, attempt unauthorized access, or submit content that is abusive or deceptive. We may restrict access to protect the site, users or our systems.</p>

<h2>Third-party services and links</h2>
<p>The website may link to third-party websites or use third-party services, including Google reporting and content delivery networks. Those services are governed by their own terms and privacy notices. Ech El Bee does not control third-party sites and is not responsible for their content or availability.</p>

<h2>Content and availability</h2>
<p>We take reasonable care to keep information useful and the website available, but we do not promise uninterrupted access or that every page, tool or listed specification will always be error-free or current. We may update, suspend or discontinue website features. To the extent permitted by law, the website and free tools are provided without warranties beyond those that cannot legally be excluded.</p>

<h2>Intellectual property</h2>
<p>Unless a page says otherwise, Ech El Bee owns or is licensed to use the site's original branding, text and design. Product names, logos and specifications belonging to manufacturers remain with their respective owners. You may use the site for lawful personal or business enquiries; you may not republish substantial site content or branding without permission.</p>

<h2>Liability</h2>
<p>To the extent permitted by applicable law, Ech El Bee is not liable for indirect or consequential loss arising from use of the general website or free browser tools. Nothing in these terms excludes liability that cannot legally be excluded, or changes rights available under applicable consumer-protection law.</p>

<h2>Changes and governing law</h2>
<p>We may revise these terms by publishing an updated version here. The laws of India apply, subject to mandatory legal protections and the jurisdiction of the competent courts in Jaipur, Rajasthan.</p>

<h2>Contact</h2>
<p>Questions about these terms: <a href="mailto:support@echelbee.in">support@echelbee.in</a> · <a href="tel:+917891010104">+91 78910 10104</a><br>ECH EL BEE PIXEL 2 PAPER, 299 (Basement) Mandir Marg, Mahaveer Nagar, Durgapura, Jaipur – 302018, Rajasthan, India.</p>
HTML
        ),
    );
}

add_action('init', function () {
    foreach (eblegal_page_definitions() as $slug => $definition) {
        if (get_page_by_path($slug, OBJECT, 'page')) { continue; }
        wp_insert_post(array(
            'post_type' => 'page',
            'post_status' => 'publish',
            'post_title' => $definition['title'],
            'post_name' => $slug,
            'post_content' => $definition['content'],
            'comment_status' => 'closed',
            'ping_status' => 'closed',
        ));
    }
}, 99);

add_action('wp_footer', function () {
    if (is_admin()) { return; }
    echo '<nav class="eblegal-footer" aria-label="Legal information"><a href="' . esc_url(home_url('/privacy-policy/')) . '">Privacy Policy</a><span aria-hidden="true">·</span><a href="' . esc_url(home_url('/terms-of-service/')) . '">Terms of Service</a></nav>';
    echo '<style>.eblegal-footer{display:flex;justify-content:center;gap:12px;align-items:center;padding:14px 18px;font:inherit;font-size:13px;color:#66736c}.eblegal-footer a{color:inherit;text-decoration:underline;text-underline-offset:3px}.eblegal-footer a:hover{color:#9b4c2c}</style>';
}, 40);
