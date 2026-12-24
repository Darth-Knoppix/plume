// Shared WebGPU / Metal kernels. X runs fastest, followed by Z, then Y.
struct Params {
  flow: vec4f, // seconds, rise, turbulence, crosswind
  camera: vec4f, // yaw, pitch, pixels per cell, density
  screen: vec4f, // width, height, dt, damping
  clock: vec4f, // tick, seconds since tick, warmup, steps
}
@group(0) @binding(0) var<uniform> cfg: Params;
@group(0) @binding(1) var<storage,read> src: array<vec4f,37632>;
@group(0) @binding(2) var<storage,read_write> dst: array<vec4f,37632>;
struct Particle { current:vec4f, previous:vec4f }
@group(0) @binding(3) var<storage,read_write> tracers: array<Particle,70000>;
@group(0) @binding(4) var<storage,read> points: array<Particle,70000>;
@group(0) @binding(5) var cloud: texture_2d<f32>;

@group(0) @binding(6) var blueNoise: texture_2d<f32>;
@group(0) @binding(7) var<uniform> outputStep: f32;

@group(0) @binding(8) var linearSampler: sampler;

// Palette values are sRGB. Accumulate and composite smoke in linear light.
fn linearRGB(encoded:vec3f)->vec3f {
  return select(pow((encoded+.055)/1.055,vec3f(2.4)),encoded/12.92,encoded<=vec3f(.04045));
}
fn encodeSRGB(linear:vec3f)->vec3f {
  let c=clamp(linear,vec3f(0),vec3f(1));
  return select(1.055*pow(c,vec3f(1./2.4))-.055,12.92*c,c<=vec3f(.0031308));
}

fn velocity(pos: vec3f) -> vec3f {
  let p=clamp(pos,vec3f(0),vec3f(26.99,46.99,26.99));
  let cell=vec3u(p);
  let n=cell.x+cell.y*784u+cell.z*28u;
  let f=fract(p);
  let bottom=mix(mix(src[n],src[n+1],f.x),mix(src[n+28],src[n+29],f.x),f.z);
  let top=mix(mix(src[n+784],src[n+785],f.x),mix(src[n+812],src[n+813],f.x),f.z);
  return mix(bottom,top,f.y).xyz;
}
fn border(i:u32)->bool {
  let x=i%28u;
  let z=(i/28u)%28u;
  return x==0u || x==27u || z==0u || z==27u || i<784u || i>=36848u;
}
fn drift()->vec3f { return vec3f(cfg.flow.w,cfg.flow.y,0); }

@compute @workgroup_size(128)
fn advect(@builtin(global_invocation_id) id:vec3u) {
  let i=id.x;
  if(i>=37632u){return;}
  if(border(i) || cfg.flow.x==0.){dst[i]=vec4f(0);return;}
  let p=vec3f(f32(i%28u),f32(i/784u),f32((i/28u)%28u));
  let phase=p.y*.48-cfg.flow.x*2.6;
  let force=vec3f(3.5*sin(phase)+6.*sin(p.z*.84+phase*1.47),
    5.*cos(p.x*.85+p.z*.63+cfg.flow.x*2.1),
    3.*cos(phase*.73)+6.*cos(p.x*.97-phase))*min(p.y*.17,1.)*cfg.flow.z;
  let dt=cfg.screen.z;
  let v=velocity(p-dt*(src[i].xyz+drift()))*cfg.screen.w+force*dt;
  dst[i]=vec4f(v,src[i].w*.8);
}

// Jacobi iterations alternate two grids, so each invocation reads a stable snapshot.
@compute @workgroup_size(128)
fn pressure(@builtin(global_invocation_id) id:vec3u) {
  let i=id.x;
  if(i>=37632u){return;}
  if(border(i)){dst[i]=vec4f(0);return;}
  let a=src[i-1];let b=src[i+1];let c=src[i-784];let d=src[i+784];
  let e=src[i-28];let f=src[i+28];
  let div=(b.x-a.x+d.y-c.y+f.z-e.z)*.5;
  dst[i]=vec4f(src[i].xyz,(a.w+b.w+c.w+d.w+e.w+f.w-div)/6.);
}
@compute @workgroup_size(128)
fn projectField(@builtin(global_invocation_id) id:vec3u) {
  let i=id.x;
  if(i>=37632u){return;}
  if(border(i)){dst[i]=vec4f(0);return;}
  let grad=vec3f(src[i+1].w-src[i-1].w,src[i+784].w-src[i-784].w,src[i+28].w-src[i-28].w);
  dst[i]=vec4f(src[i].xyz-grad*.5,src[i].w);
}
@compute @workgroup_size(128)
fn transport(@builtin(global_invocation_id) id:vec3u) {
  let i=id.x;
  if(i>=70000u){return;}
  let t=cfg.flow.x;
  var p=tracers[i].current;
  if(t==0.) {p=vec4f(-1.,0.,0.,-7.5*f32(i)/70000.);}
  let previous=p;
  p.w+=cfg.screen.z;
  if(p.w>=0.){
    if(p.w>8. || p.y>=46.9 || min(p.x,p.z)<0. || max(p.x,p.z)>=27.){
      let a=f32(i)*2.4+t*7.;
      let r=.92*sqrt(f32(i%173u)/173.);
      p=vec4f(13.5+r*cos(a),0.,13.5+r*sin(a),0.);
    }else{
      let v=velocity(p.xyz)+drift();
      p=vec4f(p.xyz+cfg.screen.z*vec3f(v.x,max(.5,v.y),v.z),p.w);
    }
  }
  // Never interpolate across a respawn at the emitter.
  tracers[i]=Particle(p,select(previous,p,p.w<=0.));
}

struct Sprite {
  @builtin(position) pos:vec4f,
  @location(0) uv:vec2f,
  @location(1) tint:vec4f,
}
@vertex fn billboard(@builtin(vertex_index) vertexId:u32,@builtin(instance_index) idx:u32)->Sprite {
  let uv=vec2f(f32(vertexId%2u),f32(vertexId/2u))*2.-1.;
  let frame=points[idx];
  let particle=mix(frame.previous,frame.current,clamp(cfg.clock.y/cfg.screen.z,0.,1.));
  if(particle.w<0.){
    return Sprite(vec4f(2.,2.,0.,1.),uv,vec4f(0.));
  }
  let p=particle.xyz-vec3f(13.5,0.,13.5);
  let cam=cfg.camera;
  let x=p.x*cos(cam.x)-p.z*sin(cam.x);
  let z=p.z*cos(cam.x)+p.x*sin(cam.x);
  let y=p.y*cos(cam.y)-z*sin(cam.y);
  let scale=cam.z*100./(100.-p.y*sin(cam.y)-z*cos(cam.y));
  let radius=.47+smoothstep(0.,28.,p.y)*.71;
  let xy=(vec2f(x,y)+uv*radius)*scale*2./cfg.screen.xy-vec2f(0.,.57);
  let edge=1.-smoothstep(9.,13.4,max(abs(p.x),abs(p.z)));
  let fade=(1.-smoothstep(26.,46.,p.y))*(1.-smoothstep(5.5,8.,particle.w));
  let cold=mix(vec3f(.32,.43,.72),vec3f(.81,.89,1.),smoothstep(-6.,5.,z+.36*x))
    +vec3f(.14,.08,.03)*smoothstep(6.,27.,p.y);
  let hot=mix(vec3f(1.,.52,.2),vec3f(1.,.87,.7),smoothstep(0.,2.,p.y));
  let alpha=.014*cam.w*edge*fade*step(0.,particle.w);
  return Sprite(vec4f(xy,0.,1.),uv,vec4f(linearRGB(mix(hot,cold,smoothstep(1.,6.,p.y))),alpha));
}
@fragment fn deposit(s:Sprite)->@location(0) vec4f {
  let f=max(0.,1.-dot(s.uv,s.uv));
  return vec4f(s.tint.rgb,1.)*(s.tint.a*f*f);
}
@vertex fn fullscreen(@builtin(vertex_index) i:u32)->@builtin(position) vec4f {
  return vec4f(vec2f(f32(i%2u),f32(i/2u))*4.-1.,0.,1.);
}
fn ring(r:f32,radius:f32,width:f32)->f32 {
  return 1.-smoothstep(0.,width,abs(r-radius));
}
@fragment fn resolveSmoke(@builtin(position) pos:vec4f)->@location(0) vec4f {
  let uv=pos.xy/cfg.screen.xy;
  let cam=cfg.camera;
  let xy=(uv-vec2f(.5,.785))*cfg.screen.xy/cam.z;
  let local=vec2f(xy.x,xy.y/sin(cam.y));
  let r=length(local);
  let world=vec2f(dot(local,vec2f(cos(cam.x),sin(cam.x))),dot(local,vec2f(-sin(cam.x),cos(cam.x))))/max(.01,1.+local.y*cos(cam.y)*.01);
  let g=abs(fract(world/3.+.5)-.5)*3./max(fwidth(world),vec2f(.01));
  let grid=(1.-smoothstep(0.,1.,min(g.x,g.y)))*(1.-smoothstep(4.,32.,length(world)));
  var bg=mix(vec3f(.08,.11,.17),vec3f(.024,.031,.055),smoothstep(0.,.65,length(uv-vec2f(.5,.55))));
  bg+=vec3f(.36,.52,.8)*(.15*grid+.38*ring(r,6.,.14)+.21*ring(r,9.,.12));
  bg+=vec3f(1.,.46,.16)*(.46*exp(-.57*r)+.4*ring(r,3.,.12)+.9*ring(r,1.6,.23));
  bg=mix(bg,vec3f(1.,.94,.82),1.-smoothstep(1.2,1.42,r));
  let pixel=vec2i(pos.xy);
  let sum=textureSampleLevel(cloud,linearSampler,uv,0.);
  let d=sum.a;
  let shade=textureSampleLevel(cloud,linearSampler,uv-vec2f(6.,8.)/cfg.screen.xy,0.).a;
  let light=sum.rgb/max(.0001,d)*(.68+.45/(1.+.9*shade)+.14*clamp(d-shade,-1.,1.));
  let rgb=encodeSRGB(mix(linearRGB(bg),light,1.-exp(-.85*d)));
  // Shared threshold across RGB avoids coloured speckles in neutral areas.
  let noise=textureLoad(blueNoise,pixel%vec2i(64),0).r-.5;
  return vec4f(rgb+noise*outputStep,1.);
}
