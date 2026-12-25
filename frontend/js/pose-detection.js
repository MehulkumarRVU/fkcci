// PocketCoach AI - Pose Detection Module
// This module handles MediaPipe Pose detection

// Pinned so the browser can cache the model files for a year (immutable on
// jsDelivr) instead of re-checking an unversioned URL every week. Keep in
// step with the <script> tags that load pose.js.
const MEDIAPIPE_POSE_VERSION = '0.5.1675469404';
const MEDIAPIPE_POSE_BASE = `https://cdn.jsdelivr.net/npm/@mediapipe/pose@${MEDIAPIPE_POSE_VERSION}`;

// MediaPipe model complexity: 0 = lite (2.5 MB download), 1 = full (5.7 MB),
// 2 = heavy (24.9 MB). Heavy is far too slow for phones and low-end laptops,
// so it is only used when explicitly chosen via
// localStorage.pocketcoach_pose_model = 'heavy'.
const POSE_MODEL_BY_NAME = { lite: 0, full: 1, heavy: 2 };
const TARGET_FPS = 30;
// If the full model averages below this after warm-up, drop to lite.
const MIN_COMFORTABLE_FPS = 15;

function isLowPowerDevice() {
    const ua = navigator.userAgent || '';
    const isMobile = (navigator.userAgentData && navigator.userAgentData.mobile)
        || /Android|iPhone|iPad|iPod|Mobile/i.test(ua)
        // iPadOS reports itself as a Mac.
        || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
    const connection = navigator.connection || {};
    const saveData = connection.saveData || /(^|-)2g$/.test(connection.effectiveType || '');
    const cores = navigator.hardwareConcurrency || 0;
    const memoryGb = navigator.deviceMemory || 0; // Chromium only; 0 = unknown
    return Boolean(isMobile || saveData || (cores && cores <= 4) || (memoryGb && memoryGb <= 4));
}

function choosePoseModelComplexity() {
    let override = null;
    try {
        override = localStorage.getItem('pocketcoach_pose_model');
    } catch (error) {
        override = null;
    }
    if (override && override in POSE_MODEL_BY_NAME) {
        return POSE_MODEL_BY_NAME[override];
    }
    return isLowPowerDevice() ? POSE_MODEL_BY_NAME.lite : POSE_MODEL_BY_NAME.full;
}

// What to tell the user when the camera did not start.
async function cameraProblem(error) {
    const name = error && error.name;
    if (name === 'NotAllowedError' || name === 'SecurityError') {
        if (/system/i.test(error.message || '')) {
            return 'Your computer is blocking the camera for this browser. Allow the browser under Camera in the system privacy settings, restart it, and try again.';
        }
        let state = '';
        try {
            state = (await navigator.permissions.query({ name: 'camera' })).state;
        } catch (unsupported) {
            // Firefox and older Safari cannot say; the general answer below fits both cases.
        }
        if (state === 'prompt') {
            return 'The camera was not allowed. Press Start Camera again and choose Allow.';
        }
        return 'The camera is blocked for this site. Click the icon to the left of the web address, set Camera to Allow, then reload the page.';
    }
    if (name === 'NotFoundError' || name === 'OverconstrainedError') {
        return 'No camera was found. Connect one and try again.';
    }
    if (name === 'NotReadableError' || name === 'AbortError') {
        return 'The camera is busy. Close other apps or tabs that use it and try again.';
    }
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        return 'The camera only works on a secure address: https, or localhost on this computer.';
    }
    return 'The camera could not be started. Reload the page and try again.';
}

class PoseDetector {
    constructor() {
        this.pose = null;
        this.camera = null;
        this.isRunning = false;
        this.starting = null;
        this.startId = 0;
        this.startProblem = ''; // why the last start failed, in words for the user
        this.cancelStart = null;
        this.sent = null; // the frame the model is working on: its start and size
        this.onResultsCallback = null;
        this.videoElement = null;
        this.canvasElement = null;
        this.canvasCtx = null;
        this.lastFrameTime = Date.now();
        this.fps = 0;
        this.frameInFlight = false;
        this.paused = false;
        this.lastVideoTime = -1;
        this.lastSentAt = 0;
        this.modelComplexity = null;
        this.autoDowngraded = false;
        this.perfWindowStart = 0;
        this.perfWindowFrames = 0;
        this.onModelChangeCallback = null;
        this.trackingState = 'initializing';
        this.trackingMisses = 0;
        this.trackingCallback = null;
        // Opt-in background segmentation ("subject isolation") - off by
        // default since it's WASM-heavy and changes the whole visual.
        this.isolateSubject = false;
    }

    async initialize(videoElement, canvasElement) {
        this.videoElement = videoElement;
        this.canvasElement = canvasElement;
        this.canvasCtx = canvasElement.getContext('2d');

        // Initialize MediaPipe Pose
        this.pose = new Pose({
            locateFile: (file) => `${MEDIAPIPE_POSE_BASE}/${file}`
        });

        this.modelComplexity = choosePoseModelComplexity();
        this.pose.setOptions({
            // Lite on phones/low-end laptops, full elsewhere (see
            // choosePoseModelComplexity). It was always the 24.9 MB heavy
            // model, which made phones download ~26 MB and run at a few FPS.
            modelComplexity: this.modelComplexity,
            smoothLandmarks: true,
            // Segmentation is only needed for "Isolate Subject"; computing
            // it every frame when that's off was wasted work.
            enableSegmentation: this.isolateSubject,
            smoothSegmentation: this.isolateSubject,
            minDetectionConfidence: 0.5,
            minTrackingConfidence: 0.5
        });

        this.pose.onResults((results) => this.onResults(results));
        
        console.log('Pose detector initialized');
    }

    // Resolves to true once the camera runs. A second call while it is starting
    // shares the first one's result instead of opening a second stream.
    startCamera() {
        if (this.isRunning) return Promise.resolve(true);
        if (!this.starting) {
            const starting = this.openCamera(++this.startId).finally(() => {
                if (this.starting === starting) this.starting = null;
            });
            this.starting = starting;
        }
        return this.starting;
    }

    async openCamera(startId) {
        let stream = null;
        this.startProblem = '';
        // stopCamera() was called while this start was waiting for permission or video.
        const cancelled = () => {
            if (startId === this.startId) return false;
            stream.getTracks().forEach(track => track.stop());
            if (this.videoElement.srcObject === stream) this.videoElement.srcObject = null;
            return true;
        };
        try {
            if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
                throw new Error('Camera access needs a secure (https) page in a modern browser.');
            }
            try {
                // MediaPipe scales every frame down to 256x256, so 640x480 is
                // plenty and far cheaper than 720p on phones. ideal-only so
                // no camera rejects the request.
                stream = await navigator.mediaDevices.getUserMedia({
                    audio: false,
                    video: {
                        facingMode: 'user',
                        width: { ideal: 640 },
                        height: { ideal: 480 },
                        frameRate: { ideal: TARGET_FPS }
                    }
                });
            } catch (constraintError) {
                if (constraintError && (constraintError.name === 'NotAllowedError' || constraintError.name === 'SecurityError')) {
                    throw constraintError;
                }
                stream = await navigator.mediaDevices.getUserMedia({ video: true, audio: false });
            }

            if (cancelled()) return false;
            this.videoElement.srcObject = stream;
            this.videoElement.muted = true;
            this.videoElement.setAttribute('playsinline', 'true');
            this.videoElement.setAttribute('autoplay', 'true');
            
            await new Promise((resolve) => {
                this.videoElement.onloadedmetadata = resolve;
                this.cancelStart = resolve; // stopCamera(): metadata will never come
            });

            if (cancelled()) return false;
            await this.videoElement.play();
            if (cancelled()) return false;

            this.syncCanvasToVideo();
            // Phones rotate: the stream's dimensions change, so keep the
            // canvas and frame shape in step with them.
            this.videoElement.onresize = () => this.syncCanvasToVideo();

            this.isRunning = true;
            this.lastVideoTime = -1;
            this.perfWindowStart = 0;
            this.perfWindowFrames = 0;
            this.trackingState = 'searching';
            this.trackingMisses = 0;
            this.emitTrackingState();
            this.detectFrame(startId);
            
            console.log('Camera started');
            return true;

        } catch (error) {
            if (stream) {
                stream.getTracks().forEach(track => track.stop());
            }
            if (startId !== this.startId) return false;
            if (this.videoElement) {
                this.videoElement.srcObject = null;
            }
            console.error('Error starting camera:', error);
            this.startProblem = await cameraProblem(error);
            return false;
        }
    }

    // Match the canvas to the camera's real frame size and give the
    // container the same shape, so the skeleton lines up with the athlete on
    // any camera (portrait phones, 16:9 webcams, 4:3 USB cameras) and no part
    // of the body is cropped.
    syncCanvasToVideo() {
        const width = this.videoElement.videoWidth;
        const height = this.videoElement.videoHeight;
        if (!width || !height) return;
        if (this.canvasElement.width !== width) this.canvasElement.width = width;
        if (this.canvasElement.height !== height) this.canvasElement.height = height;
        const container = this.videoElement.parentElement;
        if (container) container.style.aspectRatio = `${width} / ${height}`;
    }

    // Stops running the model (not the camera) while a session is paused,
    // saving battery; the camera preview keeps playing.
    setPaused(paused) {
        this.paused = Boolean(paused);
    }

    stopCamera() {
        this.isRunning = false;
        this.starting = null;
        this.startId += 1;
        if (this.cancelStart) this.cancelStart();
        this.cancelStart = null;
        this.trackingState = 'stopped';
        this.trackingMisses = 0;
        this.emitTrackingState();

        if (this.videoElement && this.videoElement.srcObject) {
            const tracks = this.videoElement.srcObject.getTracks();
            tracks.forEach(track => track.stop());
            this.videoElement.srcObject = null;
        }

        // Clear canvas
        if (this.canvasCtx) {
            this.canvasCtx.clearRect(0, 0, this.canvasElement.width, this.canvasElement.height);
        }

        console.log('Camera stopped');
    }

    // One loop per start: a loop from before a stop ends instead of joining the new one.
    async detectFrame(startId) {
        if (!this.isRunning || startId !== this.startId) return;

        const now = performance.now();
        const video = this.videoElement;
        // Only run the model on a new camera frame, at most TARGET_FPS times a
        // second, and not while paused or in a background tab. The display
        // can refresh at 60-144 Hz; running inference that often only drained
        // batteries.
        const shouldSend = !this.frameInFlight
            && !this.paused
            && !document.hidden
            && video.readyState >= video.HAVE_CURRENT_DATA
            && video.currentTime !== this.lastVideoTime
            && now - this.lastSentAt >= 1000 / TARGET_FPS - 2;

        if ((this.paused || document.hidden) && !this.autoDowngraded) {
            // Paused/background time isn't slowness: restart the FPS check.
            this.perfWindowStart = 0;
        }

        if (shouldSend) {
            this.frameInFlight = true;
            this.lastVideoTime = video.currentTime;
            this.lastSentAt = now;
            this.sent = { startId, width: video.videoWidth, height: video.videoHeight };
            try {
                await this.pose.send({ image: this.videoElement });
            } catch (error) {
                console.error('Pose detection failed for video frame:', error);
                if (startId === this.startId) {
                    this.trackingState = 'error';
                    this.emitTrackingState();
                }
            } finally {
                this.frameInFlight = false;
            }
        }

        requestAnimationFrame(() => this.detectFrame(startId));
    }

    onResults(results) {
        // A late answer after the camera was stopped, or stopped and started again.
        if (!this.isRunning || (this.sent && this.sent.startId !== this.startId)) return;
        // Calculate FPS
        const now = Date.now();
        this.fps = Math.round(1000 / Math.max(1, now - this.lastFrameTime));
        this.lastFrameTime = now;
        this.checkPerformance(now);

        // Clear canvas
        this.canvasCtx.save();
        this.canvasCtx.clearRect(0, 0, this.canvasElement.width, this.canvasElement.height);

        // Subject isolation: paint an opaque composite (person over a
        // solid backdrop) that covers the raw <video> element sitting
        // beneath this canvas - off by default, toggled via setIsolateSubject.
        if (this.isolateSubject && results.segmentationMask) {
            this.drawSubjectIsolation(results);
        }

        if (results.poseLandmarks) {
            const quality = this.getLandmarkQuality(results.poseLandmarks);
            this.trackingMisses = quality.reliable ? 0 : this.trackingMisses + 1;
            this.trackingState = quality.reliable ? 'tracking' : 'degraded';
        } else {
            this.trackingMisses += 1;
            this.trackingState = this.trackingMisses >= 3 ? 'lost' : 'searching';
        }
        this.emitTrackingState();

        // Draw pose landmarks if detected
        if (results.poseLandmarks) {
            this.drawLandmarks(results.poseLandmarks);
            this.drawConnections(results.poseLandmarks);
        }

        this.canvasCtx.restore();

        // Call callback with results
        if (this.onResultsCallback && results.poseLandmarks) {
            this.onResultsCallback(results.poseLandmarks);
        }
    }

    drawSubjectIsolation(results) {
        const ctx = this.canvasCtx;
        const w = this.canvasElement.width;
        const h = this.canvasElement.height;

        // Keep only the person: draw the segmentation mask, then use it
        // as an alpha mask to composite in the matching video frame.
        ctx.drawImage(results.segmentationMask, 0, 0, w, h);
        ctx.globalCompositeOperation = 'source-in';
        ctx.drawImage(results.image, 0, 0, w, h);

        // Solid backdrop behind the isolated person, replacing the
        // original background.
        ctx.globalCompositeOperation = 'destination-over';
        ctx.fillStyle = '#101820';
        ctx.fillRect(0, 0, w, h);

        ctx.globalCompositeOperation = 'source-over';
    }

    setIsolateSubject(enabled) {
        this.isolateSubject = enabled;
        if (this.pose) {
            this.pose.setOptions({
                enableSegmentation: enabled,
                smoothSegmentation: enabled
            });
        }
    }

    // After a warm-up, if the full model can't keep a usable frame rate on
    // this device, switch to the lite model once.
    checkPerformance(now) {
        if (this.autoDowngraded || this.modelComplexity === null || this.modelComplexity === 0) return;
        if (!this.perfWindowStart) {
            // Skip the first results: they include model download/compile.
            this.perfWindowStart = now + 3000;
            this.perfWindowFrames = 0;
            return;
        }
        if (now < this.perfWindowStart) return;
        this.perfWindowFrames += 1;
        const elapsed = now - this.perfWindowStart;
        if (elapsed < 4000) return;
        const averageFps = (this.perfWindowFrames * 1000) / elapsed;
        if (averageFps < MIN_COMFORTABLE_FPS) {
            this.autoDowngraded = true;
            this.modelComplexity = POSE_MODEL_BY_NAME.lite;
            this.pose.setOptions({ modelComplexity: this.modelComplexity });
            console.log(`Pose model switched to lite (averaged ${averageFps.toFixed(1)} FPS)`);
            if (this.onModelChangeCallback) this.onModelChangeCallback('lite', averageFps);
        } else {
            // Fast enough: stop measuring.
            this.autoDowngraded = true;
        }
    }

    setOnModelChangeCallback(callback) {
        this.onModelChangeCallback = callback;
    }

    drawLandmarks(landmarks) {
        // Draw individual landmarks as circles
        landmarks.forEach((landmark, index) => {
            if (landmark.visibility > 0.5) {
                const x = landmark.x * this.canvasElement.width;
                const y = landmark.y * this.canvasElement.height;

                this.canvasCtx.beginPath();
                this.canvasCtx.arc(x, y, 5, 0, 2 * Math.PI);
                this.canvasCtx.fillStyle = '#D3EBF9';
                this.canvasCtx.fill();
            }
        });
    }

    drawConnections(landmarks) {
        // Define pose connections (simplified)
        const connections = [
            [11, 12], // Shoulders
            [11, 13], [13, 15], // Left arm
            [12, 14], [14, 16], // Right arm
            [11, 23], [12, 24], // Torso
            [23, 24], // Hips
            [23, 25], [25, 27], // Left leg
            [24, 26], [26, 28], // Right leg
        ];

        this.canvasCtx.strokeStyle = '#D3EBF9';
        // Scale with the frame so lines aren't hairlines on big frames or
        // blobs on small ones.
        this.canvasCtx.lineWidth = Math.max(2, Math.round(this.canvasElement.width / 210));

        connections.forEach(([startIdx, endIdx]) => {
            const start = landmarks[startIdx];
            const end = landmarks[endIdx];

            if (start.visibility > 0.5 && end.visibility > 0.5) {
                const startX = start.x * this.canvasElement.width;
                const startY = start.y * this.canvasElement.height;
                const endX = end.x * this.canvasElement.width;
                const endY = end.y * this.canvasElement.height;

                this.canvasCtx.beginPath();
                this.canvasCtx.moveTo(startX, startY);
                this.canvasCtx.lineTo(endX, endY);
                this.canvasCtx.stroke();
            }
        });
    }

    setOnResultsCallback(callback) {
        this.onResultsCallback = callback;
    }

    setOnTrackingStateCallback(callback) {
        this.trackingCallback = callback;
        this.emitTrackingState();
    }

    emitTrackingState() {
        if (this.trackingCallback) {
            this.trackingCallback({
                state: this.trackingState,
                consecutiveMisses: this.trackingMisses
            });
        }
    }

    getTrackingState() {
        return {
            state: this.trackingState,
            consecutiveMisses: this.trackingMisses
        };
    }

    getFPS() {
        return this.fps;
    }

    // Size in pixels of the frame the latest landmarks came from (the camera may
    // have been turned since), or of the video before any; 0 x 0 until the video
    // has metadata. Landmark x/y are fractions of width/height, so angle maths
    // needs it - see pose-aspect.js.
    getFrameSize() {
        if (this.sent && this.sent.startId === this.startId && this.sent.width) {
            return { width: this.sent.width, height: this.sent.height };
        }
        const video = this.videoElement;
        return { width: (video && video.videoWidth) || 0, height: (video && video.videoHeight) || 0 };
    }

    // Convert landmarks to simple format for API. Rounded to 4 decimal
    // places (a tenth of a pixel on a 1000 px frame): MediaPipe returns ~17
    // digits, which roughly doubled the JSON sent over mobile data.
    landmarksToArray(landmarks) {
        const round = (value, places) => {
            if (!Number.isFinite(value)) return value;
            const factor = 10 ** places;
            return Math.round(value * factor) / factor;
        };
        return landmarks.map(lm => ({
            x: round(lm.x, 4),
            y: round(lm.y, 4),
            z: round(lm.z, 4),
            visibility: round(lm.visibility, 3)
        }));
    }

    getLandmarkQuality(landmarks) {
        const keyIndices = [11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28];
        const valid = keyIndices.filter(index => {
            const landmark = landmarks[index];
            return landmark
                && Number.isFinite(landmark.x)
                && Number.isFinite(landmark.y)
                && Number.isFinite(landmark.z)
                && landmark.visibility >= 0.5;
        }).length;
        return {
            coverage: valid / keyIndices.length,
            reliable: valid / keyIndices.length >= 0.5
        };
    }
}

console.log('Pose detection module loaded');
