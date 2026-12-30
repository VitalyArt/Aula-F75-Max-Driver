// Load the same model as the desktop apps, including offline file:// previews.
async function loadKeyboard(loader) {
  if (location.protocol !== "file:") return loader.loadAsync("assets/F75Max.glb");
  await new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = "assets/F75Max.js";
    script.onload = resolve;
    script.onerror = reject;
    document.head.append(script);
  });
  const binary = atob(window.aulaModel);
  delete window.aulaModel;
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return loader.parseAsync(bytes.buffer, "");
}

async function mountKeyboard(T) {
  const art = document.querySelector(".keyboard-art");
  const canvas = document.createElement("canvas");
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: true });
  if (!gl) return;
  const renderer = new T.WebGLRenderer({ canvas, context: gl, alpha: true });
  const { scene: model } = await loadKeyboard(new T.GLTFLoader());
  const scene = new T.Scene();
  const pivot = new T.Group();
  const camera = new T.OrthographicCamera(-1, 1, 1, -1, .1, 100);
  camera.position.z = 40;
  const white = new T.MeshBasicMaterial({color: 0xeeeeee});
  model.traverse(node => {
    if (node.userData.hidden) node.visible = false;
    if (["lamp", "legend"].includes(node.userData.role)) {
      node.traverse(child => { if (child.isMesh) child.material = white; });
    }
  });
  const box = new T.Box3().setFromObject(model);
  model.position.sub(box.getCenter(new T.Vector3()));
  const width = box.getSize(new T.Vector3()).x;
  pivot.add(model);
  const key = new T.DirectionalLight(0xffffff, 4);
  key.position.set(-4, 5, 7);
  const rim = new T.DirectionalLight(0xffffff, 7);
  rim.position.set(3, 6, -2);
  scene.add(pivot, key, rim, new T.HemisphereLight(0xffffff, 0xaaaaaa, 1.8));
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  let frame = 0;
  function draw() {
    frame = 0;
    const offset = motion.matches ? 0 : Math.min(innerHeight * .18, Math.max(0, scrollY) * .42);
    art.style.translate = "0 " + offset + "px";
    const rect = art.getBoundingClientRect();
    if (rect.bottom < 0 || rect.top > innerHeight) return;
    const p = motion.matches ? 0 : Math.min(1, Math.max(0, scrollY / (rect.top + scrollY - offset + rect.height * .55)));
    pivot.rotation.set(-.54 - .60*p, -.28 + 1.45*p, .19 - .52*p, "ZXY");
    renderer.render(scene, camera);
    art.classList.add("ready");
  }
  function schedule() {
    if (!frame) frame = requestAnimationFrame(draw);
  }
  function resize() {
    const w = art.clientWidth, h = art.clientHeight;
    if (!w || !h) return;
    const half = width * .59;
    camera.left = -half;
    camera.right = half;
    camera.top = half * h / w;
    camera.bottom = -camera.top;
    camera.updateProjectionMatrix();
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    renderer.setSize(w, h, false);
    schedule();
  }
  canvas.addEventListener("webglcontextlost", () => art.classList.remove("ready"));
  canvas.addEventListener("webglcontextrestored", resize);
  art.append(canvas);
  new ResizeObserver(resize).observe(art);
  motion.addEventListener("change", schedule);
  window.addEventListener("scroll", schedule, { passive: true });
  resize();
}

if (window.AulaThree) mountKeyboard(window.AulaThree).catch(console.warn);
