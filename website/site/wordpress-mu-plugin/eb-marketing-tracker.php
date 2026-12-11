<?php
/**
 * Plugin Name: Ech El Bee Marketing Tracker
 * Description: Loads the consent-aware, first-party website marketing tracker.
 */

if (!defined('ABSPATH')) exit;

add_action('wp_enqueue_scripts', function () {
    if (is_admin()) return;
    $trackerFile = ABSPATH . 'marketing-tracker.js';
    $version = is_file($trackerFile) ? (string)filemtime($trackerFile) : '1.0.0';
    wp_enqueue_script(
        'eb-marketing-tracker',
        home_url('/marketing-tracker.js'),
        array(),
        $version,
        true
    );
}, 30);
