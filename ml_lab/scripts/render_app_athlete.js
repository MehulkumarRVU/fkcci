// Renders the website's athlete once per sport for the phone app: mobile/assets/athlete/<pose>.png (convert to WebP
// afterwards) and the matching joints, mobile/assets/demo/athlete_poses.json.
//
// A Playwright function: serve frontend/ on port 3000, set ROOT, and run it with a page. The camera is the one that
// mobile/lib/ui/athlete_3d.dart uses for its points, so points and picture lie on top of each other.
async (page) => {
  const ROOT = '/path/to/fkcci/mobile/assets/';
  const SIZE = 1200, PERIOD = { gym: 3.4, rehabilitation: 4.4, stretching: 6, badminton: 3, table_tennis: 2.2, placement: 5, mobility_training: 6.5, home_workouts: 3.6, calisthenics: 4 };
  await page.setViewportSize({ width: SIZE, height: SIZE });
  await page.goto('http://localhost:3000/pages/for-coaches.html');
  await page.evaluate(async () => {
    document.documentElement.innerHTML = '<head><style>*{margin:0}html,body{background:transparent}canvas{width:100vw;height:100vh;display:block}</style></head><body><canvas id="c"></canvas></body>';
    const { createAthlete } = await import('/js/athlete3d.js?render=' + Date.now());
    window.A = await createAthlete(document.getElementById('c'), { poses: '/assets/poses.json', points: 100 });
    A.render(0);
  });
  const joints = {};
  for (const name of ['guard', 'boxing', ...Object.keys(PERIOD)]) {
    joints[name] = await page.evaluate(([name, period]) => {
      const pose = { guard: 'boxer', boxing: 'punch' }[name] || name;
      Object.assign(A.state, { birth: 1, floor: 0, skeleton: 0, flag: 0, reach: 1, pose, yaw: -.45, x: 0, distance: 5.4, y: 1, height: 1 });
      A.render(0);
      A.render(period || 4.2); // a whole repetition later: back at its first position
      const top = Math.max(...A.joints.map((j) => j.y));
      A.state.y = A.state.height = Math.max(.42, top * .52);
      A.render(0);
      return A.joints.slice(0, 19).map((j) => j.toArray().map((v) => +v.toFixed(3)));
    }, [name, PERIOD[name]]);
    await page.screenshot({ path: `${ROOT}athlete/${name}.png`, omitBackground: true });
  }
  const [file] = await Promise.all([page.waitForEvent('download'), page.evaluate((text) => {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([text]));
    a.download = 'poses.json';
    a.click();
  }, JSON.stringify(joints))]);
  await file.saveAs(`${ROOT}demo/athlete_poses.json`);
  return Object.keys(joints).length;
}
