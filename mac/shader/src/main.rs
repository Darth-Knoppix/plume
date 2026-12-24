use naga::{back::msl, valid::*};

fn main() {
    let source = std::fs::read_to_string("plume.wgsl").unwrap();
    let module = naga::front::wgsl::parse_str(&source)
        .unwrap_or_else(|e| panic!("{}", e.emit_to_string(&source)));
    let info = Validator::new(ValidationFlags::all(), Capabilities::empty())
        .validate(&module).unwrap_or_else(|e| panic!("{}", e.emit_to_string(&source)));
    let mut options = msl::Options {
        lang_version: (2, 4), fake_missing_bindings: false, ..Default::default()
    };
    for entry in &module.entry_points {
        let mut map = msl::EntryPointResources::default();
        for binding in 0..=8 {
            let mut slot = msl::BindTarget::default();
            if matches!(binding, 5 | 6) { slot.texture = Some((binding - 5) as u8); }
            else if binding == 8 { slot.sampler = Some(msl::BindSamplerTarget::Resource(0)); }
            else { slot.buffer = Some(binding as u8); }
            slot.mutable = matches!(binding, 2 | 3);
            map.resources.insert(naga::ResourceBinding { group: 0, binding }, slot);
        }
        options.per_entry_point_map.insert(entry.name.clone(), map);
    }
    let (metal, result) = msl::write_string(&module, &info, &options, &Default::default()).unwrap();
    for (entry, name) in module.entry_points.iter().zip(result.entry_point_names) {
        assert_eq!(entry.name, name.unwrap());
    }
    print!("{metal}");
}
