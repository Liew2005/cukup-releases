const apiBase = 'https://cukup-worker.YOUR-SUBDOMAIN.workers.dev';

/// Your payment link, added to the messages that ask friends to pay you back. Change it in Settings.
const defaultPayLink = 'https://example.com/your-payment-link';

/// Where new builds are announced: your own server, which reads them from a private repo. Signed-in phones only.
/// Empty turns update checks off.
const updateFeed = '$apiBase/update/latest';
