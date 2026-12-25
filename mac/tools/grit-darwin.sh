#!/usr/bin/env bash
# ClearPath macOS: makes the grit headers of the MAC build's branded strings on Linux (grit itself, target "darwin";
# no Apple software involved), then the Mac rename list app/web3_brand_rename_ids_mac.inc.
# Reads the shared Chromium tree (only reads it); writes only to <out dir> and the Mac branch.
#   tools/grit-darwin.sh <out dir>
# The defines are the Linux build's grit command (out/Static/obj/... branded_strings) with the platform ones changed
# for Mac: -t darwin, use_aura/use_ozone false, use_titlecase true, use_nss_certs/enable_vr/enable_openxr false.
# ON THE MAC: compare with the real build's headers (out/Mac*/gen/chrome/grit/branded_strings.h) and re-run the
# generator against those if any ID differs.
set -euo pipefail
M="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$(cd "$M/../engine/src" && pwd)"
O="${1:?out dir}"; mkdir -p "$O/chrome" "$O/components"
cd "$S/out/Static"
export PYTHONPATH="$S/brave/script"
COMMON=(-D DEVTOOLS_GRD_PATH=gen/third_party/devtools-frontend/src/front_end/devtools_resources -D SHARED_INTERMEDIATE_DIR=gen
  -D _google_chrome=false -D _is_chrome_for_testing_branded=false -D reven=false -D toolkit_views=true -D use_aura=false
  -D use_ozone=false -D use_titlecase=true -D is_desktop_android=false -D scale_factors=2x -E branding_path_component=brave
  -E root_gen_dir=gen -E root_src_dir=../../ -E CHROMIUM_BUILD=chromium -t darwin)
CHROME=(-D enable_arcore=false -D enable_cardboard=false -D enable_compose=true -D enable_openxr=false -D enable_printing=true
  -D enable_extensions=true -D enable_extensions_core=true -D enable_hangout_services_extension=false -D enable_pdf_ink2=true
  -D enable_pdf_save_to_drive=true -D enable_dice_support=true -D enable_pdf=true -D enable_print_preview=true
  -D enable_screen_capture=true -D enable_supervised_users=true -D enable_vr=false -D enable_webui_certificate_viewer=true
  -D enable_webui_contextual_tasks_composebox=true -D enable_webui_ntp=true -D is_official_build=false -D safe_browsing_mode=1
  -D optimize_webui=true -D chrome_root_store_cert_management_ui=true -D use_nss_certs=false -D webnn_enable_graph_dump=true)
PY=../../third_party/cpython3/host/bin/python3
"$PY" ../../tools/grit/grit.py -i ../../chrome/app/brave_strings.grd build -o "$O/chrome" "${COMMON[@]}" "${CHROME[@]}" \
  --translate-genders -f gen/tools/gritsettings/default_resource_ids > "$O/chrome.log" 2>&1
"$PY" ../../tools/grit/grit.py -i ../../components/components_brave_strings.grd build -o "$O/components" "${COMMON[@]}" \
  --translate-genders -f gen/tools/gritsettings/default_resource_ids > "$O/components.log" 2>&1
python3 "$M/tools/make-rename-ids-mac.py" "$S" "$O/chrome/grit/branded_strings.h" \
  "$O/components/grit/components_branded_strings.h" "$M/src/brave/app/web3_brand_rename_ids_mac.inc" > "$O/skipped.txt"
echo "rename list: $(grep -c '^IDS_' "$M/src/brave/app/web3_brand_rename_ids_mac.inc") IDs; skipped list: $O/skipped.txt"
