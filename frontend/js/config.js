// PocketCoach AI - Frontend configuration
// Load this before any script that calls the backend.
(function () {
    var PRODUCTION_API_URL = 'https://pocketcoach-ai-backend.onrender.com';
    var LOCAL_API_URL = 'http://localhost:8080';

    var host = window.location.hostname;
    var isLocal = window.location.protocol === 'file:' ||
        host === 'localhost' || host === '127.0.0.1' || host === '';

    window.POCKETCOACH_API_URL = isLocal ? LOCAL_API_URL : PRODUCTION_API_URL;

    // The free Render instance sleeps when idle and takes up to ~1 minute to wake.
    // Ping it as soon as a page loads so it is awake by the time the user acts.
    if (window.fetch) {
        fetch(window.POCKETCOACH_API_URL + '/health').catch(function () {});
    }
})();
