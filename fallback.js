function fallback(canvas,wasm){
const sim=simulation(wasm);
const gl = canvas.getContext('webgl2', {alpha:true, antialias:false});
if (!gl) throw Error('Enable WebGL 2 to run Plume.');
if ('drawingBufferColorSpace' in gl) gl.drawingBufferColorSpace='srgb';
gl.disable(gl.DITHER); // The final pass applies a known, unbiased threshold.
let program = gl.createProgram();
function shader(type, source) {
  const s = gl.createShader(type);
  gl.shaderSource(s, source);
  gl.compileShader(s);
  if (!gl.getShaderParameter(s,gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(s));
  gl.attachShader(program,s);
}
shader(gl.VERTEX_SHADER,`#version 300 es
layout(location=0) in vec4 particle;
uniform vec4 camera;
uniform vec2 resolution;
out vec4 tint;
void main(){
  vec3 p = particle.xyz - vec3(13.5,0.,13.5);
  float h = p.y;
  float x = p.x*cos(camera.x) - p.z*sin(camera.x);
  float z = p.z*cos(camera.x) + p.x*sin(camera.x);
  float y = h*cos(camera.y) - z*sin(camera.y);
  float depth = h*sin(camera.y) + z*cos(camera.y);
  float scale = camera.z * 100. / (100.-depth);
  gl_Position = vec4(vec2(x,y)*scale*2./resolution - vec2(0.,.57),0.,1.);
  float size = 0.94 + smoothstep(0.,28.,h)*1.42;
  gl_PointSize = size*scale;
  float edge = 1.-smoothstep(9.,13.4,max(abs(p.x),abs(p.z)));
  float fade = (1.-smoothstep(26.,46.,h))*(1.-smoothstep(5.5,8.,particle.w));
  float alpha = .014 * camera.w * edge * fade * step(0.,particle.w);
  vec3 cold = mix(vec3(.32,.43,.72),vec3(.81,.89,1.),smoothstep(-6.,5.,z+.36*x));
  cold += vec3(.14,.08,.03)*smoothstep(6.,27.,h);
  vec3 hot = mix(vec3(1.,.52,.2),vec3(1.,.87,.7),smoothstep(0.,2.,h));
  vec3 c=mix(hot,cold,smoothstep(1.,6.,h));
  tint=vec4(mix(pow((c+.055)/1.055,vec3(2.4)),c/12.92,lessThanEqual(c,vec3(.04045))),alpha);
}`);
shader(gl.FRAGMENT_SHADER,`#version 300 es
precision highp float;
in vec4 tint;
out vec4 color;
void main(){
  vec2 d = gl_PointCoord*2.-1.;
  float f = max(0.,1.-dot(d,d));
  color = vec4(tint.rgb,tint.a*f*f);
}`);
gl.linkProgram(program);
if (!gl.getProgramParameter(program,gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
gl.useProgram(program);
gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());
gl.enableVertexAttribArray(0);
gl.vertexAttribPointer(0,4,gl.FLOAT,false,0,0);
gl.enable(gl.BLEND);
gl.blendFuncSeparate(gl.SRC_ALPHA,gl.ONE_MINUS_SRC_ALPHA,gl.ONE,gl.ONE_MINUS_SRC_ALPHA);
const camera = gl.getUniformLocation(program,'camera');
const resolution = gl.getUniformLocation(program,'resolution');
// Accumulate optical depth before compositing so thin wisps survive
// even when each particle contributes less than one 8-bit color step.
const cloud = program;
const target = gl.createFramebuffer(), texture = gl.createTexture();
const floating = gl.getExtension('EXT_color_buffer_float');
let allocated = false;
program = gl.createProgram();
shader(gl.VERTEX_SHADER,`#version 300 es
void main(){
  vec2 p = vec2(gl_VertexID == 1 ? 3. : -1.,gl_VertexID == 2 ? 3. : -1.);
  gl_Position = vec4(p,0.,1.);
}`);
shader(gl.FRAGMENT_SHADER,`#version 300 es
precision highp float;
uniform highp sampler2D cloud;
uniform highp sampler2D noiseMap;
uniform vec3 camera;
uniform bool additive;
out vec4 color;
float ring(float r,float radius,float width){
  return 1.-smoothstep(0.,width,abs(r-radius));
}
void main(){
  ivec2 p=ivec2(gl_FragCoord.xy);
  ivec2 size=textureSize(cloud,0);
  vec2 uv=gl_FragCoord.xy/vec2(size);
  uv.y=1.-uv.y;
  vec2 xy=(uv-vec2(.5,.785))*vec2(size)/camera.z;
  vec2 local=vec2(xy.x,xy.y/sin(camera.y));
  float r=length(local);
  float c=cos(camera.x),s=sin(camera.x);
  vec2 world=mat2(c,-s,s,c)*local/max(.01,1.+local.y*cos(camera.y)*.01);
  vec2 g=abs(fract(world/3.+.5)-.5)*3./max(fwidth(world),vec2(.01));
  float grid=(1.-smoothstep(0.,1.,min(g.x,g.y)))*(1.-smoothstep(4.,32.,length(world)));
  vec3 bg=mix(vec3(.08,.11,.17),vec3(.024,.031,.055),smoothstep(0.,.65,length(uv-vec2(.5,.55))));
  bg+=vec3(.36,.52,.8)*(.15*grid+.38*ring(r,6.,.14)+.21*ring(r,9.,.12));
  bg+=vec3(1.,.46,.16)*(.46*exp(-.57*r)+.4*ring(r,3.,.12)+.9*ring(r,1.6,.23));
  bg=mix(bg,vec3(1.,.94,.82),1.-smoothstep(1.2,1.42,r));
  bg=mix(pow((bg+.055)/1.055,vec3(2.4)),bg/12.92,lessThanEqual(bg,vec3(.04045)));
  vec4 sum=texelFetch(cloud,p,0);
  float d=sum.a;
  vec3 light=sum.rgb/max(.0001,d);
  float shade=texelFetch(cloud,clamp(p+ivec2(-6,8),ivec2(0),size-1),0).a;
  float alpha=additive ? 1.-exp(-.85*d) : d;
  light*=.68+.45/(1.+.9*shade)+.14*clamp(d-shade,-1.,1.);
  vec3 rgb=clamp(mix(bg,light,alpha),0.,1.);
  rgb=mix(1.055*pow(rgb,vec3(1./2.4))-.055,12.92*rgb,lessThanEqual(rgb,vec3(.0031308)));
  float noise=texelFetch(noiseMap,p%64,0).r-.5;
  color=vec4(rgb+noise/255.,1.);
}`);
gl.linkProgram(program);
if (!gl.getProgramParameter(program,gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
gl.bindTexture(gl.TEXTURE_2D,texture);
gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.NEAREST);

gl.activeTexture(gl.TEXTURE1);
gl.bindTexture(gl.TEXTURE_2D,gl.createTexture());
gl.texImage2D(gl.TEXTURE_2D,0,gl.R8,64,64,0,gl.RED,gl.UNSIGNED_BYTE,blueNoise);
gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.NEAREST);
gl.activeTexture(gl.TEXTURE0);
gl.useProgram(program);
gl.uniform1i(gl.getUniformLocation(program,'noiseMap'),1);
gl.uniform1i(gl.getUniformLocation(program,'additive'),floating?1:0);
const sceneCamera=gl.getUniformLocation(program,'camera');
let warmup=210, accumulated=0;
return {
reset(){warmup=0;sim.reset();accumulated=0},
render(elapsed,running,controls,resized){
  const [lift,curl,wind,yaw,pitch,scale,density]=controls;
  if(running){
    accumulated+=elapsed;
    const start=performance.now();
    while(warmup>0 || accumulated>=1/30){
      sim.advance(lift,curl,wind);
      if(warmup>0) warmup--;
      else accumulated-=1/30;
      if(performance.now()-start>22)break;
    }
    accumulated=Math.min(accumulated,.1);
  }

  gl.useProgram(cloud);
  gl.bindFramebuffer(gl.FRAMEBUFFER,target);
  if(resized || !allocated){
    gl.texImage2D(gl.TEXTURE_2D,0,floating?gl.RGBA16F:gl.RGBA8,canvas.width,canvas.height,
      0,gl.RGBA,floating?gl.HALF_FLOAT:gl.UNSIGNED_BYTE,null);
    gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,texture,0);
    if(gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE) throw Error('Smoke texture unavailable');
    gl.viewport(0,0,canvas.width,canvas.height);
    gl.uniform2f(resolution,canvas.width,canvas.height);
    allocated=true;
  }
  gl.enable(gl.BLEND);
  const dst=floating?gl.ONE:gl.ONE_MINUS_SRC_ALPHA;
  gl.blendFuncSeparate(gl.SRC_ALPHA,dst,gl.ONE,dst);
  gl.clear(gl.COLOR_BUFFER_BIT);
  gl.uniform4f(camera,yaw,pitch,scale,density);
  gl.bufferData(gl.ARRAY_BUFFER,sim.points,gl.DYNAMIC_DRAW);
  gl.drawArrays(gl.POINTS,0,sim.points.length/4);
  gl.disable(gl.BLEND);
  gl.bindFramebuffer(gl.FRAMEBUFFER,null);
  gl.useProgram(program);
  gl.uniform3f(sceneCamera,yaw,pitch,scale);
  gl.drawArrays(gl.TRIANGLES,0,3);
}
};
}
