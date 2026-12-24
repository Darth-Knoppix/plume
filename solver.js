function simulation(wasm, count = 70000) {
  const e = new WebAssembly.Instance(new WebAssembly.Module(wasm)).exports;
  e.__wasm_call_ctors?.();
  const size = 28 * 28 * 48 * 4;
  let a = e.blood_alloc(size * 4, 16);
  let b = e.blood_alloc(size * 4, 16);
  const p = e.blood_alloc(count * 16, 16);
  if (!a || !b || !p) throw Error("Unable to allocate the simulation grid");
  const points = new Float32Array(e.memory.buffer, p, count * 4);
  let tick = 0;
  function reset() {
    tick = 0;
    for (const grid of [a,b]) new Float32Array(e.memory.buffer, grid, size).fill(0);
    for (let n = 0; n < count; n++) {
      points[n*4] = -1;
      points[n*4+3] = -7.5 * n / count;
    }
  }
  reset();
  return { points, reset, advance(lift = 6, curl = 1, wind = 0) {
    e.step(a,size,b,size,p,points.length,tick++/30,lift,curl,wind);
    [a,b] = [b,a];
  }};
}
