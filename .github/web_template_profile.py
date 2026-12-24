# SCons profile for building a stripped Heredita Web export template.
# Usage (from a matching Godot source checkout with Emscripten activated):
#   scons platform=web target=template_release threads=no generate_bundle=yes profile=/path/to/Heredita/.github/web_template_profile.py
#
# Cache the resulting bin/godot.web.template_release.wasm32.nothreads.zip
# (once per Godot version) and point export_presets.cfg custom_template/release at it.

# Core optimizations
optimize = "size"
lto = "full"
debug_symbols = "no"
deprecated = "no"
vulkan = "no"
d3d12 = "no"
metal = "no"
opengl3 = "yes"

# Physics (removed in favor of analytical floor/camera clamping)
disable_physics_2d = "yes"
disable_physics_3d = "yes"
module_jolt_physics_enabled = "no"
module_godot_physics_2d_enabled = "no"
module_godot_physics_3d_enabled = "no"
module_raycast_enabled = "no"
module_vhacd_enabled = "no"

# Navigation / XR / Unused 3D extras
disable_navigation_2d = "yes"
disable_navigation_3d = "yes"
module_openxr_enabled = "no"
module_mobile_vr_enabled = "no"
module_gridmap_enabled = "no"
module_csg_enabled = "no"
module_meshoptimizer_enabled = "no"
module_xatlas_unwrap_enabled = "no"
module_betsy_enabled = "no"
module_basis_universal_enabled = "no"

# Networking (Heredita uses raw WebSocketPeer / HTTPRequest only)
module_enet_enabled = "no"
module_multiplayer_enabled = "no"
module_webrtc_enabled = "no"
module_upnp_enabled = "no"
module_mbedtls_enabled = "no"

# Audio codecs (no audio assets currently shipped)
module_vorbis_enabled = "no"
module_ogg_enabled = "no"
module_theora_enabled = "no"
module_minimp3_enabled = "no"

# Unused asset formats (keep svg, png, jpg, bmp, webp, freetype, zip, regex, fastlz, zstd)
module_dds_enabled = "no"
module_ktx_enabled = "no"
module_hdr_enabled = "no"
module_tga_enabled = "no"
module_tinyexr_enabled = "no"
module_gltf_enabled = "no"
module_fbx_enabled = "no"
module_camera_enabled = "no"
module_jsonrpc_enabled = "no"
module_gdscript_enabled = "yes"
