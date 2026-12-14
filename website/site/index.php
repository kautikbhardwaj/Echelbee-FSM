<?php
/** WordPress front controller. Its absence caused the production homepage 404. */
define('WP_USE_THEMES', true);
require __DIR__ . '/wp-blog-header.php';
