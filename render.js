const $ = id => document.getElementById(id);
const canvas = $('view');

let backend;
if(location.hash!=='#webgl'){
  try {backend=await webGPU(canvas,wasm)}
  catch(err){console.warn('WebGPU unavailable',err)}
}
canvas.dataset.backend=backend?'WebGPU':'WebGL 2';
if(!backend) backend=fallback(canvas,wasm);
let yaw = -.32, pitch = .29, zoom = 1, scale, dirty = true;
function draw(elapsed=0) {
  const ratio = Math.min(devicePixelRatio,2);
  const resized = canvas.width !== Math.round(innerWidth*ratio) || canvas.height !== Math.round(innerHeight*ratio);
  if (resized) canvas.width = Math.round(innerWidth*ratio);
  if (resized) canvas.height = Math.round(innerHeight*ratio);
  scale = Math.min(canvas.height/68,canvas.width/29)*zoom;

  backend.render(elapsed,!paused,[+$('lift').value,+$('curl').value,+$('wind').value,
    yaw,pitch,scale,+$('density').value,canvas.width,canvas.height],resized);
  dirty=false;
}
let paused=false, drag;
function pause(value) {
  paused=value;
  if(paused) $('fps').textContent='— FPS';
  $('play').querySelector('path').setAttribute('d',paused?'M6 4L19 12L6 20Z':'M6 5h3v14H6zM15 5h3v14h-3z');
  $('play').ariaLabel=paused?'Play':'Pause';
  $('play').title=$('play').ariaLabel+' (Space)';
}
$('play').onclick=()=>pause(!paused);
$('restart').onclick=()=>{backend.reset();pause(false)};
$('settings').onclick=()=>{
  $('panel').hidden=!$('panel').hidden;
  $('settings').setAttribute('aria-expanded',!$('panel').hidden);
};
if(!document.fullscreenEnabled) $('full').style.display='none';
$('full').onclick=()=>document.fullscreenElement?document.exitFullscreen():document.documentElement.requestFullscreen();
function labels(){
  $('fps').hidden=!$('showFPS').checked;
  $('speed').value=(+$('lift').value/6).toFixed(2)+'×';
  $('amount').value=Math.round(100*$('curl').value)+'%';
  $('drift').value=(+$('wind').value).toFixed(1);
  $('opacity').value=Math.round(100*$('density').value)+'%';
  if(paused) draw();
}
$('panel').oninput=labels;
$('defaults').onclick=()=>{
  $('showFPS').checked=false;
  for(const el of document.querySelectorAll('input[type=range]')) el.value=el.defaultValue;
  yaw=-.32;pitch=.29;zoom=1;dirty=true;labels();
};
labels();
window.onresize=()=>dirty=true;
canvas.onpointerdown=e=>{
  canvas.setPointerCapture(e.pointerId);
  drag=[e.clientX,e.clientY,yaw,pitch];
};
canvas.onlostpointercapture=()=>drag=null;
canvas.onpointermove=e=>{
  if(!drag)return;
  yaw=drag[2]-(e.clientX-drag[0])*.009;
  pitch=Math.max(.08,Math.min(1.25,drag[3]+(e.clientY-drag[1])*.005));
  dirty=true;
};
canvas.onwheel=e=>{
  e.preventDefault();
  zoom=Math.min(2.4,Math.max(.5,zoom*Math.exp(-e.deltaY*.001)));
  dirty=true;
};
window.onkeydown=e=>{
  if(e.code==='Space' && !e.target.matches('button,input')){e.preventDefault();pause(!paused)}
  if(e.key==='r') $('restart').click();
  if(e.key==='Escape'&&!$('panel').hidden) $('settings').click();
};

let previous=performance.now(), last=previous, frames=0;
function frame(now){
  if(!paused || dirty){draw(Math.min(.1,(now-previous)/1000));frames++}
  previous=now;
  if(now-last>600){
    $('fps').textContent=paused?'— FPS':Math.round(1000*frames/(now-last))+' FPS';
    frames=0;last=now;
  }
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
