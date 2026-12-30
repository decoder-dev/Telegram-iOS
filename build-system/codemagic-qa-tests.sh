#!/bin/bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
for test in \
  Tests/Camera/live_photo_upload.py \
  Tests/Camera/round_video_upload.py \
  Tests/Camera/round_video_gallery.py \
  Tests/Customization/relay_and_media.py \
  Tests/Customization/profile_preferences_layout.py \
  Tests/Customization/bookmark_facets.py \
  Tests/Customization/disclosure_stacked_layout.py \
  Tests/IndependentRelease/bookmark_route_regression.py \
  Tests/IndependentRelease/folder_startup_regression.py \
  Tests/IndependentRelease/folder_storage_regression.py \
  Tests/IndependentRelease/inline_bots_regression.py \
  Tests/Customization/fork_regressions.py \
  Tests/Upstream13/siri_objc_names.py \
  Tests/Upstream13/passcode.py \
  Tests/ClientAdditions/quality.py \
  Tests/ClientAdditions/menu_layout.py \
  Tests/NetworkRecovery/run.py \
  Tests/ArchiveLock/run.py \
  Tests/ArchiveLock/theme_lifetime.py \
  Tests/ManagedProxy/run.py \
  Tests/MenuPresentation/run.py
do
  echo "Running $test"
  python3 "$test"
done
python3 -m unittest Tests.Upstream13.donut_oct13 Tests.Upstream13.donut_oct18
python3 -m unittest discover -s Tests/SimulatorInteractions
python3 -m unittest discover -s Tests/IndependentRelease
python3 -m unittest discover -s Tests/IndependentRelease/UXNext
# New deterministic feature, cancellation and bounded-work tests execute on the Mac,
# in addition to the independent real interaction matrix. No iOS results inferred from these.
for test in Tests/Customization/banana_ux_next_*.py Tests/Customization/banana_voice_shortcuts.py Tests/Customization/banana_signature_*.py Tests/Customization/banana_smart_shelf.py Tests/Customization/banana_conversation_chrome.py Tests/Customization/profile_pop_lifecycle.py Tests/Customization/banana_gift_checkout.py Tests/Customization/banana_reminder_ledger.py Tests/Customization/dark_incoming_prompt_accessibility.py Tests/Customization/profile_music_and_folder_geometry.py Tests/Customization/settings_row_wide_toggle.py Tests/IndependentRelease/UXNext/*_regression.py; do
  echo "Running $test"
  python3 "$test"
done
echo "QA preflight passed"
