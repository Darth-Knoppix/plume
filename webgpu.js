async function webGPU(canvas, wasm) {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) throw Error('No WebGPU adapter');
  const device = await adapter.requestDevice();
  const format = navigator.gpu.getPreferredCanvasFormat();
  const module = device.createShaderModule({code: `/*WGSL*/`});
  const buffer = size => device.createBuffer({size,usage:GPUBufferUsage.STORAGE});
  const grids = [buffer(37632*16),buffer(37632*16)];
  const particles = buffer(70000*32);
  const params = device.createBuffer({size:64,usage:GPUBufferUsage.UNIFORM|GPUBufferUsage.COPY_DST});
  const sampler=device.createSampler({minFilter:'linear',magFilter:'linear'});
  const noise=device.createTexture({size:[64,64],format:'r8unorm',
    usage:GPUTextureUsage.COPY_DST|GPUTextureUsage.TEXTURE_BINDING});
  device.queue.writeTexture({texture:noise},blueNoise,{bytesPerRow:64},[64,64]);
  const outputStep=device.createBuffer({size:4,usage:GPUBufferUsage.UNIFORM|GPUBufferUsage.COPY_DST});
  device.queue.writeBuffer(outputStep,0,new Float32Array([1/255]));
  function group(pipeline,bindings) {
    const entries = Object.entries(bindings).map(([key,value]) => ({
      binding:Number(key), resource:(key==='5'||key==='6'||key==='8') ? value : {buffer:value}
    }));
    return device.createBindGroup({layout:pipeline.getBindGroupLayout(0),entries});
  }
  const kernels = ['advect','pressure','projectField','transport'];
  const additive = {srcFactor:'one',dstFactor:'one',operation:'add'};
  const [advect,pressure,project,transport,sprites,resolve] = await Promise.all([
    ...kernels.map(entryPoint=>device.createComputePipelineAsync({
      layout:'auto',compute:{module,entryPoint}
    })),
    device.createRenderPipelineAsync({
      layout:'auto',vertex:{module,entryPoint:'billboard'},primitive:{topology:'triangle-strip'},
      fragment:{module,entryPoint:'deposit',targets:[{format:'rgba16float',blend:{color:additive,alpha:additive}}]}
    }),
    device.createRenderPipelineAsync({
      layout:'auto',vertex:{module,entryPoint:'fullscreen'},
      fragment:{module,entryPoint:'resolveSmoke',targets:[{format}]}
    })
  ]);
  device.pushErrorScope('validation');
  const flow = group(advect,{0:params,1:grids[0],2:grids[1]});
  const solve = grids.map((g,i)=>group(pressure,{1:grids[1-i],2:g}));
  const gradient = group(project,{1:grids[1],2:grids[0]});
  const move = group(transport,{0:params,1:grids[0],3:particles});
  const draw = group(sprites,{0:params,4:particles});
  const validation = await device.popErrorScope();
  if(validation) throw validation;
  const e = new WebAssembly.Instance(new WebAssembly.Module(wasm)).exports;
  e.__wasm_call_ctors?.();
  const ptr = e.blood_alloc(64,16);
  const state = new Float32Array(e.memory.buffer,ptr,16);
  state.fill(0);
  state[14]=210;
  const context = canvas.getContext('webgpu');
  context.configure({device,format,alphaMode:'opaque',colorSpace:'srgb'});
  let texture, view, composite, lost=false;
  function fail(message) {
    lost=true;
    document.getElementById('error').textContent=message+' · Reload with #webgl for compatibility mode.';
    document.getElementById('fps').hidden=true;
  }
  device.lost.then(info=>fail('GPU device lost: '+info.message));
  device.onuncapturederror=event=>fail(event.error.message);
  function tick(passes) {
    const encoder=device.createCommandEncoder();
    const pass=encoder.beginComputePass();
    function run(kernel,bindings,n=37632){
      pass.setPipeline(kernel);
      pass.setBindGroup(0,bindings);
      pass.dispatchWorkgroups(Math.ceil(n/128));
    }
    run(advect,flow);
    for(let i=0;i<passes;i++) run(pressure,solve[i%2]);
    run(project,gradient);
    run(transport,move,70000);
    pass.end();
    device.queue.submit([encoder.finish()]);
  }
  return {
    reset(){state.fill(0,12)},
    render(elapsed,running,controls) {
      if(lost)return;
      const {width,height}=canvas;
      const ratio=Math.min(1,1080/height);
      const sw=Math.max(1,Math.round(width*ratio)), sh=Math.max(1,Math.round(height*ratio));
      if(!texture || texture.width!==sw || texture.height!==sh){
        texture?.destroy();
        texture=device.createTexture({size:[sw,sh],format:'rgba16float',
          usage:GPUTextureUsage.RENDER_ATTACHMENT|GPUTextureUsage.TEXTURE_BINDING});
        view=texture.createView();
        composite=group(resolve,{0:params,5:view,6:noise.createView(),7:outputStep,8:sampler});
      }
      state.set(controls,1);
      const passes=e.plume_frame(ptr,16,elapsed,Number(running));
      const start=state[0];
      // Queue writes are ordered between submissions so each tick sees its own time.
      for(let i=0;i<Math.max(1,state[15]);i++){
        state[0]=start+i*state[10];
        device.queue.writeBuffer(params,0,state.buffer,ptr,64);
        if(state[15])tick(passes);
      }
      const encoder=device.createCommandEncoder();
      function renderPass(output,pipeline,bindings,vertices,instances) {
        const pass=encoder.beginRenderPass({colorAttachments:[{
          view:output,loadOp:'clear',clearValue:[0,0,0,0],storeOp:'store'
        }]});
        pass.setPipeline(pipeline);
        pass.setBindGroup(0,bindings);
        pass.draw(vertices,instances);
        pass.end();
      }
      renderPass(view,sprites,draw,4,70000);
      renderPass(context.getCurrentTexture().createView(),resolve,composite,3,1);
      device.queue.submit([encoder.finish()]);
    }
  };
}
