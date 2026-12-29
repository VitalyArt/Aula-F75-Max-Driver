// One offline Filament scene for WebKitGTK, WKWebView and Android WebView.
// The native bridge accepts only load status and an index into the exported keyboard.
'use strict';
function notify(message) {
    if (window.Aula) window.Aula.post(String(message));
    else if (window.webkit?.messageHandlers?.aula) window.webkit.messageHandlers.aula.postMessage(String(message));
    else console.log('AULA', message);
}
function fail(reason) {
    console.error(String(reason));
    notify('failed');
}
window.addEventListener('error', e => fail(e.message));
window.addEventListener('unhandledrejection', e => fail(e.reason));
function bytes(name) {
    return new Promise((resolve,reject) => {
        const xhr = new XMLHttpRequest();
        xhr.open('GET',name);
        xhr.responseType = 'arraybuffer';
        xhr.onload = () => xhr.response?.byteLength ? resolve(new Uint8Array(xhr.response)) : reject(name);
        xhr.onerror = () => reject(name);
        xhr.send();
    });
}
const board = document.querySelector('#board');
const lcd = document.querySelector('#lcd');
board.addEventListener('webglcontextlost', () => fail('WebGL context lost'));
async function boot() {
    const [binary,wasmBinary] = await Promise.all([bytes('F75Max.glb'),bytes('filament.wasm')]);
    const meta = JSON.parse(new TextDecoder().decode(binary.subarray(20,20+new DataView(binary.buffer).getUint32(12,true))));
    const factory = Filament;
    Filament = Object.assign(() => factory({wasmBinary}),factory);
    Filament.init([], () => start(Filament,binary,meta));
}
function start(F,binary,meta) {
    const engine = F.Engine.create(board, {alpha:true});
    const scene = engine.createScene(), view = engine.createView();
    const renderer = engine.createRenderer(), swap = engine.createSwapChain();
    const entity = () => F.EntityManager.get().create();
    const camera = engine.createCamera(entity());
    view.setScene(scene);
    view.setBlendMode(F.View$BlendMode.TRANSLUCENT);
    view.setCamera(camera);
    view.setMultiSampleAntiAliasingOptions({enabled:true,sampleCount:4});
    view.setBloomOptions({enabled:true,strength:0.105,levels:5,resolution:256});
    renderer.setClearOptions({clear:true,clearColor:[0,0,0,0]});
    camera.setExposureDirect(1);
    for(const [direction,intensity] of [[[.6,-.55,-1],4.3]]) {
        const light = entity();
        F.LightManager.Builder(F.LightManager$Type.DIRECTIONAL).direction(direction).intensity(intensity).build(engine,light);
        scene.addEntity(light);
    }
    // The five softboxes from the SceneKit studio, projected onto a reflection cube.
    const strips=[[22,244,176,180,1],[300,308,316,54,.86],[632,180,32,296,1],[820,250,142,116,.8],[60,64,840,12,.55]];
    const size=128, pixels=new Uint8Array(size*size*6*4);
    let offset=0;
    for(let f=0;f<6;f++) for(let j=0;j<size;j++) for(let i=0;i<size;i++) {
        const a=2*(i+.5)/size-1, b=2*(j+.5)/size-1;
        const [x,y,z]=[[1,-b,-a],[-1,-b,a],[a,1,b],[a,-1,-b],[a,-b,1],[-a,-b,-1]][f];
        const u=(.5+Math.atan2(z,x)/(2*Math.PI))*1024, v=(.5+Math.asin(y/Math.hypot(x,y,z))/Math.PI)*512;
        let intensity=.025;
        for(const [left,bottom,w,h,l] of strips) {
            if(u>=left && u<left+w && v>=bottom && v<bottom+h) intensity=l*l;
        }
        pixels[offset++]=pixels[offset++]=pixels[offset++]=255*intensity;
        pixels[offset++]=255;
    }
    const env=F.Texture.Builder().width(size).height(size).levels(8)
        .sampler(F.Texture$Sampler.SAMPLER_CUBEMAP).format(F.Texture$InternalFormat.RGBA8).build(engine);
    env.setImageCube(engine,0,F.PixelBuffer(pixels,F.PixelDataFormat.RGBA,F.PixelDataType.UBYTE));
    env.generateMipmaps(engine);
    const studio=F.IndirectLight.Builder().reflections(env).intensity(1.8).build(engine);
    scene.setIndirectLight(studio);
    const loader = engine.createAssetLoader(), model = loader.createAsset(binary);
    const rm = engine.getRenderableManager();
    const ids = new Map(), parts = new Map(), materials = new Map();
    const keys = meta.extras.keyIds;
    let pitch=.38, yaw=0, zoom=1, pending=false, frames=0;
    function redraw(count=2) {
        frames=Math.max(count,frames);
        if(!pending) { pending=true; requestAnimationFrame(draw); }
    }
    let applied=false, announced=false;
    function draw() {
        pending=false;
        if (!board.width || !board.height) return;
        renderer.render(swap,view);
        if(applied && !announced && innerWidth && innerHeight) {
            announced=true;
            requestAnimationFrame(()=>notify('ready'));
        }
        if(--frames>0) redraw(frames);
    }
    function pose() {
        const ratio = Math.min(3, Math.max(devicePixelRatio, 1400/Math.max(1,innerWidth)));
        if(board.width!==Math.round(innerWidth*ratio)) board.width=Math.max(1,Math.round(innerWidth*ratio));
        if(board.height!==Math.round(innerHeight*ratio)) board.height=Math.max(1,Math.round(innerHeight*ratio));
        const w=board.width,h=board.height;
        view.setViewport([0,0,w,h]);
        const cp=Math.cos(pitch), sp=Math.sin(pitch), cy=Math.cos(yaw), sy=Math.sin(yaw);
        const width=17.06*cy+(7.49*sp+1.8)*Math.abs(sy);
        const height=7.49*cp+1.8*sp;
        const half=Math.max(height,width*h/w)*.532/zoom;
        camera.setProjectionFov(360/Math.PI*Math.atan(half/104),w/h,75,135,F.Camera$Fov.VERTICAL);
        camera.lookAt([-104*sy,-104*sp*cy,104*cp*cy],[0,0,0],[0,cp,sp]);
        redraw();
    }
    function reset() { pitch=.38; yaw=0; zoom=1; pose(); }
    const active=new Map();
    let dragged=false, startX,startY, previous, lastReset=0;
    function centroid() {
        const [a,b=a]=active.values();
        return [(a[0]+b[0])/2,(a[1]+b[1])/2,Math.hypot(b[0]-a[0],b[1]-a[1])];
    }
    const clamp=(x,l,h)=>Math.min(h,Math.max(l,x));
    board.onpointerdown=e=>{
        if (!active.size) { dragged=false; startX=e.clientX; startY=e.clientY; }
        else dragged=true;
        board.setPointerCapture(e.pointerId);
        active.set(e.pointerId,[e.clientX,e.clientY]);
        previous=centroid();
    };
    board.onpointermove=e=>{
        if (!active.has(e.pointerId)) return;
        active.set(e.pointerId,[e.clientX,e.clientY]);
        if (Math.hypot(e.clientX-startX,e.clientY-startY)>4) dragged=true;
        if (!dragged || (e.pointerType==='touch' && active.size<2)) return;
        const point=centroid();
        yaw=clamp(yaw+(point[0]-previous[0])*2/innerWidth,-.65,.65);
        pitch=clamp(pitch-(point[1]-previous[1])/innerHeight,0,.65);
        if(previous[2] && point[2]) zoom=clamp(zoom*point[2]/previous[2],.75,2);
        previous=point;
        pose();
    };
    board.onpointercancel=e=>{active.delete(e.pointerId); dragged=true;};
    board.onpointerup=e=>{
        if(!active.delete(e.pointerId) || dragged) return;
        view.pick(Math.floor(e.clientX*board.width/innerWidth),board.height-1-Math.floor(e.clientY*board.height/innerHeight),hit=>{

            const key=ids.get(hit.renderable.getId());
            hit.renderable.delete();
            if(key==='lcd') lcd.style.display='block';
            else if(Number.isInteger(key) && key>=0) notify(key);
        });
        redraw(6);
    };
    board.onwheel=e=>{e.preventDefault();zoom=clamp(zoom*Math.exp(-e.deltaY*.002),.75,2);pose();};
    board.ondblclick=reset;
    lcd.onclick=()=>lcd.style.display='none';
    const ctx=lcd.getContext('2d',{willReadFrequently:true});
    let texture, sampler, lastImage, panel={}, lastRGB=[], lastSelected=[];
    function upload() {
        const pixels=new Uint8Array(ctx.getImageData(0,0,256,256).data.buffer);
        texture.setImage(engine,0,F.PixelBuffer(pixels,F.PixelDataFormat.RGBA,F.PixelDataType.UBYTE));
        redraw();
    }
    function clock() {
        if(lastImage || !texture) return;
        const now=new Date();
        ctx.fillStyle='#070b10';ctx.fillRect(0,0,256,256);ctx.textAlign='center';
        ctx.fillStyle='cyan';ctx.font='16px monospace';
        ctx.fillText(now.toLocaleDateString()+'    '+(panel.battery??'--')+'%',128,56);
        ctx.fillStyle='white';ctx.font='bold 38px monospace';
        ctx.fillText(now.toTimeString().slice(0,8),128,136);
        ctx.font='17px monospace';
        ['USB','BT','2.4','🔒','A','1'].forEach((label,i)=>{
            ctx.fillStyle=panel.flags?.[i]?(i>2?'#ffc51a':'cyan'):'#555';
            ctx.fillText(label,26+41*i,210);
        });
        upload();
    }
    function apply(rgb,selected=[],image='',status={}) {
        if (status.reset!==undefined && status.reset!==lastReset) {lastReset=status.reset;reset();}
        if(panel.section!==status.section) {
            lcd.style.display='none';
            active.clear();
        }
        applied=true;
        panel=status;
        for(let i=0;i<keys.length;i++) {
            const v=rgb[i]||0, on=selected.includes(i);
            if(lastRGB[i]===v && lastSelected[i]===on) continue;
            lastRGB[i]=v; lastSelected[i]=on;
            const color=[(v>>16)&255,(v>>8)&255,v&255].map(c=>(c/255)**2.2);
            for(const [role,amount,white] of [['lamp',.34,0],['cap',.005,0],['legend',2.9,.07]]) {
                const mi=materials.get(role+i);
                mi.setFloat3Parameter('emissiveFactor',color.map(c=>c*amount+white));
            }
            rm.setLayerMask(parts.get('selection'+i),1,on?1:0);
            if(on) materials.get('selection'+i).setFloat3Parameter('emissiveFactor',[2,.55,.02]);
        }
        materials.get('capsLock-1')?.setFloat3Parameter('emissiveFactor',status.flags?.[4]?[0,.3,2]:[0,0,0]);
        if (image!==null && image!==lastImage) {
            lastImage=image;
            if(image) {
                const img=new Image();
                img.onload=()=>{if(image===lastImage){ctx.drawImage(img,0,0,256,256);upload();}};
                img.src='data:image/png;base64,'+image;
            } else clock();
        }
        redraw(1);
    }
    model.loadResources(()=>{
        const byName=new Map(meta.nodes.map(n=>[n.name,n.extras]));
        for(const e of model.getRenderableEntities()) {
            const name=model.getName(e), info=byName.get(name);
            if(!info) throw Error('Missing node '+name);
            const {role,key}=info, inst=rm.getInstance(e);
            ids.set(e.getId(),role==='lcd'?'lcd':key);
            parts.set(role+key,inst);
            materials.set(role+key,rm.getMaterialInstanceAt(inst,0));
            if(info.hidden) rm.setLayerMask(inst,1,0);
            scene.addEntity(e);
        }
        if(ids.size!==351) throw Error('Incomplete model '+ids.size);
        texture=F.Texture.Builder().width(256).height(256).levels(1).format(F.Texture$InternalFormat.SRGB8_A8).build(engine);
        sampler=new F.TextureSampler(F.MinFilter.LINEAR,F.MagFilter.LINEAR,F.WrapMode.CLAMP_TO_EDGE);
        materials.get('lcd-1').setTextureParameter('emissiveMap',texture,sampler);
        window.apply=apply;
        window.addEventListener('resize',pose);
        pose();
        setInterval(clock,1000);
        notify('loaded');
    },null,null,1);
}
boot().catch(fail);
