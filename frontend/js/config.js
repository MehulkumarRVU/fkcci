// PocketCoach AI - Deployment configuration
// Load this before any other script. On the hosted site (e.g. Vercel) the API
// lives on a different domain, so point every module at the Render backend.
// Locally (localhost / Docker nginx) this stays unset and each module keeps its
// built-in fallback (port 8080 in dev, same-origin behind nginx).
(function () {
    var PRODUCTION_API_URL = 'https://pocketcoach-ai-backend.onrender.com';

    var host = window.location.hostname;
    var isLocal = window.location.protocol === 'file:' || host === '' ||
        host === 'localhost' || host === '127.0.0.1' || host === '0.0.0.0';

    if (!isLocal && !window.POCKETCOACH_API_URL) {
        window.POCKETCOACH_API_URL = PRODUCTION_API_URL;

        // The free Render instance sleeps when idle and takes up to a minute to
        // wake. Ping it on page load so it is awake by the time the user acts.
        if (window.fetch) {
            fetch(PRODUCTION_API_URL + '/health').catch(function () {});
        }
    }
})();
