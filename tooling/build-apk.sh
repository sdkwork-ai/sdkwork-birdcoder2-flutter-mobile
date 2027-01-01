#!/usr/bin/env bash
# Builds dsh-go APKs. Every APK that goes onto a phone or emulator comes from
# here, dev and release alike: each build gets a fresh versionCode (the build
# minute, see tooling/build_number.py), so it installs over the previous one and
# the system refreshes what it cached for the old build (icons included).
#
#   tooling/build-apk.sh                       release, arm64 (phone)
#   tooling/build-apk.sh -f x64                release, x64 (emulator)
#   tooling/build-apk.sh -f all                both flavors with one build number (local testing only)
#   tooling/build-apk.sh --debug -f x64 -t lib/dev/runtime_probe_main.dart
#   tooling/build-apk.sh --dry-run -f all      print the commands, build nothing
#   tooling/build-apk.sh -- --dart-define=K=V  extra flags for `flutter build apk`
#
#   -f, --flavor arm64|x64|all       default arm64
#   --release | --debug | --profile  default --release
#   -t, --target FILE                Dart entry point, relative to app/
#   -n, --build-number N             use 2..2100000000 instead of the build minute (never lower than installed)
#   --build-name X.Y.Z               version name instead of app/pubspec.yaml's
#   --keep-daemon                    leave the Gradle daemon running afterwards
#   --no-companion                   release without the licensed companion pack
#   --remote-only                    skip the phone's Linux runtime and launch helpers (DSH_REMOTE_ONLY=1)
#   --remote-chat                    separate remote-only app without phone control, overlays or APK installation
#   --beta                           embed the beta channel token (internal builds only)
#   --side                           test build that installs next to the released app
#                                    (package ...dsh_app.test, named Birdcoder 测试, own data)
#   --run                            preview track that installs next to Birdcoder and updates
#                                    only from its own feed (package ...dsh_app.run, named DSH Run)
#   --no-star                        release without the star prompt
#   --oem-domain <domain>            OEM binding domain (required in an OEM-hosting root;
#                                    else SDKWORK_OEM_DOMAIN; never a binding-key alias)
#   --sdkwork-profile <profileId>    materialized Flutter profile (default standalone.production)
#   --surface <surfaceId>            Flutter surface from etc/client-env.materialization.json
#   --dry-run                        print what would run
#
# The version name comes from app/pubspec.yaml; its `+N` is only a placeholder.
# Public release builds ask GitHub only, and enable the star prompt (DSH_STAR_PROMPT);
# --beta, --side, --run and --no-star builds don't. `--beta` embeds the beta channel token
# (lib/update/update_config.dart) for internal builds; the token file is
# ~/keys/dshgo-beta-channel.token (mode 600), DSH_BETA_TOKEN_FILE points
# elsewhere. Never printed, never part of a public release.
# Release builds carry the companion pack, which stays out of the repository:
# app/assets/companion/whale-girl.zip, else ~/keys/dsh-go/companion-pack-whale-girl.zip
# (DSH_COMPANION_PACK points elsewhere), credited by tooling/companion_pack.py.
# This script takes no machine locks; callers add their own.
set -euo pipefail

ROOT=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
APP="$ROOT/app"
OUT="$APP/build/app/outputs/flutter-apk"

usage() { sed -n '2,34p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "build-apk: $*" >&2; exit 1; }

flavor=arm64 mode=release target='' code='' name='' dry=0 keep_daemon=0 want_beta=0 side=0 run=0 companion=1 no_companion=0 star=1
oem_domain='' sdkwork_profile='' oem_surface=''
extra=()
remote_only=0
remote_chat=0
[[ ${DSH_REMOTE_ONLY:-} == 1 ]] && remote_only=1
while (($#)); do
  case "$1" in
    -f | --flavor) flavor=${2:?--flavor needs a value}; shift 2 ;;
    --flavor=*) flavor=${1#*=}; shift ;;
    --release | --debug | --profile) mode=${1#--}; shift ;;
    -t | --target) target=${2:?--target needs a file}; shift 2 ;;
    --target=*) target=${1#*=}; shift ;;
    -n | --build-number) code=${2:?--build-number needs a number}; shift 2 ;;
    --build-number=*) code=${1#*=}; shift ;;
    --build-name) name=${2:?--build-name needs a version}; shift 2 ;;
    --build-name=*) name=${1#*=}; shift ;;
    --oem-domain) oem_domain=${2:?--oem-domain needs a value}; shift 2 ;;
    --oem-domain=*) oem_domain=${1#*=}; shift ;;
    --sdkwork-profile) sdkwork_profile=${2:?--sdkwork-profile needs a value}; shift 2 ;;
    --sdkwork-profile=*) sdkwork_profile=${1#*=}; shift ;;
    --surface) oem_surface=${2:?--surface needs a value}; shift 2 ;;
    --surface=*) oem_surface=${1#*=}; shift ;;
    --keep-daemon) keep_daemon=1; shift ;;
    --beta) want_beta=1; shift ;;
    --side) side=1; shift ;;
    --run) run=1; shift ;;
    --no-star) star=0; shift ;;
    --no-companion) companion=0 no_companion=1; shift ;;
    --remote-only) remote_only=1; shift ;;
    --remote-chat) remote_chat=1 remote_only=1; shift ;;
    --dry-run) dry=1; shift ;;
    -h | --help) usage; exit 0 ;;
    --) shift; extra=("$@"); break ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

case "$flavor" in
  arm64 | x64) flavors=("$flavor") ;;
  all) flavors=(arm64 x64) ;;
  *) die "flavor is arm64, x64 or all: $flavor" ;;
esac
for arg in "${extra[@]}"; do
  case "$arg" in
    # The selected mode also controls the runtime preflight below.
    --build-number* | --build-name* | --flavor* | --target-platform* | \
    --release | --debug | --profile | --release=* | --debug=* | --profile=* | \
    --no-release | --no-debug | --no-profile)
      die "$arg is set by this script; use its own options" ;;
    --split-per-abi) die "--split-per-abi adds an ABI offset to versionCode; flavors already split by ABI" ;;
  esac
done

# Version name: pubspec's `version:` without the `+N` placeholder.
if [[ -z $name ]]; then
  name=$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$APP/pubspec.yaml")
fi
[[ $name =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || die "not a version name: '$name'"

# Build number: the build minute unless given.
if [[ -z $code ]]; then
  code=$(python3 "$ROOT/tooling/build_number.py")
else
  [[ $code =~ ^[0-9]+$ ]] || die "build number is a positive integer: $code"
  python3 "$ROOT/tooling/build_number.py" --check "$code" || exit 1
  code=$((10#$code))
  # Gradle treats 1 as pubspec's placeholder and replaces it with the build minute.
  ((code != 1)) || die "build number 1 is reserved for the pubspec placeholder; omit --build-number for automatic numbering"
fi
when=$(python3 "$ROOT/tooling/build_number.py" --decode "$code" 2>/dev/null || echo "custom")

platform_of() { case "$1" in arm64) echo android-arm64 ;; x64) echo android-x64 ;; esac; }

# Beta channel token: handed to flutter in a JSON file (600, shredded on exit),
# so it never shows up in the commands printed here.
beta_file=${DSH_BETA_TOKEN_FILE-$HOME/keys/dshgo-beta-channel.token}
beta_json="$APP/build/.beta-channel.json"
beta=0
# Public builds never carry the channel token: a stale beta feed would outrank
# the GitHub release in the update checker (that is how 1.0.4 stayed "latest").
if ((want_beta)) && [[ ! -s $beta_file ]]; then
  die "--beta needs a token file ($beta_file)"
fi
if ((want_beta)) && [[ $mode == release && -n $beta_file && -s $beta_file ]]; then
  # Same rule as beta-keys.sh: Git Bash (MSYS) makes the mode up, so it is only checked elsewhere.
  case "$(uname -s)" in
    MINGW*|MSYS*) ;;
    *) bits=$(stat -c %a "$beta_file")
       [[ $bits == 600 || $bits == 400 ]] || die "$beta_file is mode $bits; chmod 600 it" ;;
  esac
  beta=1
fi

# The star prompt: on in every public release build. Handed to flutter as a file
# ahead of the extra flags, so a DSH_STAR_PROMPT among them (inline, or in a later
# file) still wins: flutter merges files in order, then inline defines over them.
star_on=0
((star && !want_beta && !side && !run)) && [[ $mode == release ]] && star_on=1

if ((run)) && ((side || want_beta)); then
  die "--run cannot be combined with --side or --beta"
fi

# OEM-hosting roots select one release-enabled binding by explicit domain only.
# A non-OEM checkout (no etc/oem/oem.catalog.json) keeps the legacy single profile.
oem_active=0
oem_prepared=0
specs_root=${SDKWORK_SPECS_ROOT:-$ROOT/../sdkwork-specs}
oem_domain=${oem_domain:-${SDKWORK_OEM_DOMAIN:-}}
if [[ -f $ROOT/etc/oem/oem.catalog.json ]]; then
  oem_active=1
  [[ -n $oem_domain ]] || die "an OEM domain is required: pass --oem-domain <domain> or set SDKWORK_OEM_DOMAIN (OEM config path: etc/oem/<key>/config/<domain>/<domain>.<surfaceId>.<profileId>.json)"
  sdkwork_profile=${sdkwork_profile:-${SDKWORK_PROFILE_ID:-standalone.production}}
  [[ -d $specs_root/tools ]] || die "SDKWork specs tools not found at $specs_root/tools (set SDKWORK_SPECS_ROOT)"
  command -v node >/dev/null 2>&1 || die "node is required for Flutter OEM build verification"
  oem_domain_norm=$(printf '%s' "$oem_domain" | tr '[:upper:]' '[:lower:]')
  if [[ -z $oem_surface ]]; then
    oem_surface=$(node -e "const fs=require('fs');const m=JSON.parse(fs.readFileSync(process.argv[1],'utf8').replace(/^\\uFEFF/,''));const s=(m.surfaces||[]).filter(x=>String(x.format||'').trim()==='flutter');if(s.length===1)process.stdout.write(String(s[0].id||''));" "$ROOT/etc/client-env.materialization.json")
    [[ -n $oem_surface ]] || die "specify --surface <surfaceId> (multiple or no flutter surfaces declared in etc/client-env.materialization.json)"
  fi
  oem_env_config="etc/oem/<key>/config/$oem_domain_norm/$oem_domain_norm.$oem_surface.$sdkwork_profile.json"
else
  sdkwork_profile=${sdkwork_profile:-standalone.production}
fi

commands=()
for f in "${flavors[@]}"; do
  cmd=(flutter build apk "--$mode" --flavor "$f" --target-platform "$(platform_of "$f")"
    --build-name "$name" --build-number "$code" "--dart-define=DSH_APP_VERSION=$name+$code")
  [[ -n $target ]] && cmd+=(-t "$target")
  ((run)) && cmd+=("--dart-define=DSH_UPDATE_CHANNEL=run")
  ((remote_only)) && cmd+=("--dart-define=DSH_REMOTE_ONLY=true")
  ((remote_chat)) && cmd+=("--dart-define=DSH_REMOTE_CHAT=true")
  ((beta)) && cmd+=("--dart-define-from-file=$beta_json")
  ((star_on)) && cmd+=("--dart-define-from-file=../tooling/star-prompt-on.json")
  if ((oem_active)); then
    # The OEM domain's materialized carrier is the only build input; it is
    # regenerated by the build-context step before Flutter runs.
    cmd+=("--dart-define-from-file=env/sdkwork.$sdkwork_profile.json")
  else
    # SDKWork IAM's public application token and API origins (APP_ACCESS_TOKEN_SPEC):
    # the login gate cannot resolve tenant/app before a session without it. A
    # caller-supplied --dart-define-from-file in the extra flags still wins.
    sdkwork_env=${SDKWORK_ENV_FILE:-env/sdkwork.standalone.production.json}
    if [[ -f $APP/$sdkwork_env ]]; then
      cmd+=("--dart-define-from-file=$sdkwork_env")
    elif [[ -f $sdkwork_env ]]; then
      cmd+=("--dart-define-from-file=$sdkwork_env")
    else
      # app/env is local by repository policy; a checkout without it still builds,
      # and the login gate then reports the missing profile instead of failing
      # every request.
      echo "warning: SDKWork IAM env profile not found: $sdkwork_env (login gate will report missing configuration)" >&2
    fi
  fi
  cmd+=("${extra[@]}")
  commands+=("$(printf '%q ' "${cmd[@]}")")
done

cleanup_oem() {
  if ((oem_prepared)); then
    node "$specs_root/tools/prepare-flutter-oem-build.mjs" --root "$ROOT" --app-root app --cleanup >/dev/null 2>&1 || true
  fi
}

# Side/run builds: own package (app/android/app/build.gradle.kts).
# --side stays on the released update feed (local testing); --run is pinned to its own feed.
if ((run)); then
  [[ $mode == release ]] || die "--run is for release builds"
  export DSH_RUN_BUILD=1
  unset DSH_SIDE_BUILD
elif ((side)); then
  [[ $mode == release ]] || die "--side is for release builds"
  export DSH_SIDE_BUILD=1
  unset DSH_RUN_BUILD
else
  unset DSH_SIDE_BUILD DSH_RUN_BUILD
fi
echo "dsh-go $name ($code, $when) · $mode · ${flavors[*]}$( ((beta)) && echo ' · beta channel')$( ((side)) && echo ' · side (dsh_app.test)')$( ((run)) && echo ' · run (dsh_app.run)')$( ((star_on)) && echo ' · star prompt')"
if ((dry)); then
  if ((oem_active)); then
    node "$specs_root/tools/oem-build-context.mjs" --root "$ROOT" --oem-domain "$oem_domain_norm" --check \
      || die "OEM build context is stale for $oem_domain_norm; run node $specs_root/tools/oem-build-context.mjs --root . --oem-domain $oem_domain_norm (config: $oem_env_config)"
    node "$specs_root/tools/release-access-token-hook.mjs" --root "$ROOT" --app-root app \
      --profile "$sdkwork_profile" --oem-domain "$oem_domain_norm" --surface "$oem_surface" \
      || die "OEM access-token preflight failed for $oem_domain_norm"
  fi
  for c in "${commands[@]}"; do echo "(cd app && ${c% })"; done
  ((keep_daemon)) || echo "(cd app/android && ./gradlew --stop)"
  exit 0
fi

# Check every selected flavor before starting any build or writing build config.
# Debug/profile may intentionally exercise UI without a bundled runtime.
if [[ $mode == release && $remote_only == 0 ]]; then
  python3 -I "$ROOT/tooling/check_runtime_bundle.py" "${flavors[@]}"
fi

# Toolchain: use what's on PATH; the gitignored tooling/env.sh is the fallback.
if ! command -v flutter >/dev/null 2>&1; then
  [[ -f $ROOT/tooling/env.sh ]] && source "$ROOT/tooling/env.sh"
  command -v flutter >/dev/null 2>&1 || die "flutter is not on PATH"
fi
# The companion pack (docs/design/companion.md); a fresh checkout has none.
((companion)) && [[ $mode == release ]] || companion=0
if ((companion)) && [[ ! -f $APP/assets/companion/whale-girl.zip ]]; then
  pack=${DSH_COMPANION_PACK-$HOME/keys/dsh-go/companion-pack-whale-girl.zip}
  # A killed --no-companion build may have left the only copy here.
  if [[ ! -f $pack && -f $APP/build/.whale-girl.zip.held ]]; then
    pack="$APP/build/.whale-girl.zip.held"
  fi
  [[ -f $pack ]] || die "no companion pack at $pack; set DSH_COMPANION_PACK, or pass --no-companion"
  python3 -I "$ROOT/tooling/companion_pack.py" place "$pack"
fi
# A HarmonyOS build's plugin overrides must never reach an APK.
[[ ! -e "$ROOT/app/pubspec_overrides.yaml" ]] || die "app/pubspec_overrides.yaml is left over from a HarmonyOS build; remove it"

stop_daemon() {
  ((keep_daemon)) && return 0
  (cd "$APP/android" && ./gradlew --stop -q >/dev/null 2>&1) || true
}
drop_beta() { [[ -f $beta_json ]] && shred -u "$beta_json" 2>/dev/null || rm -f "$beta_json"; }
# --no-companion: a pack an earlier build placed waits outside the assets meanwhile.
pack_asset="$APP/assets/companion/whale-girl.zip" pack_held="$APP/build/.whale-girl.zip.held"
pack_moved=0 # only this build's own move is put back, never one a killed build left
put_back_pack() { ((!pack_moved)) || mv -f "$pack_held" "$pack_asset"; }
trap 'drop_beta; stop_daemon; put_back_pack; cleanup_oem' EXIT
if ((oem_active)); then
  node "$specs_root/tools/prepare-flutter-oem-build.mjs" --root "$ROOT" --app-root app \
    --oem-domain "$oem_domain_norm" --surface "$oem_surface" --profile "$sdkwork_profile" \
    || die "Flutter OEM build preparation failed for $oem_domain_norm ($oem_env_config)"
  oem_prepared=1
  [[ -f $APP/env/sdkwork.$sdkwork_profile.json ]] \
    || die "OEM carrier missing after build-context: app/env/sdkwork.$sdkwork_profile.json"
fi
if ((no_companion)) && [[ -f $pack_asset ]]; then
  mkdir -p "$APP/build"
  mv -f "$pack_asset" "$pack_held"
  pack_moved=1
fi
if ((beta)); then
  mkdir -p "$APP/build"
  (umask 077; python3 -c 'import json, sys; print(json.dumps({"DSH_BETA_CHANNEL_TOKEN": open(sys.argv[1]).read().strip()}))' \
    "$beta_file" >"$beta_json")
fi

# libtawcroot.so for the tawcroot launch method (the default where available), from the pinned tawc commit.
# Release builds must carry it; other builds go on without it (the option shows unavailable).
if ((!remote_only)) && ! python3 -I "$ROOT/runtime/tawcroot/build.py"; then
  [[ $mode == release ]] && die "tawcroot: libtawcroot.so did not build"
  rm -rf "$ROOT/runtime/out-tawcroot" # never package an older build's library
  echo "build-apk: building without libtawcroot.so; the tawcroot launch option will be unavailable" >&2
fi

# libdsh-pty.so for interactive root PTY sessions (unlocked only by a host-root plugin).
# Release builds must carry it; other builds go on without it (PTY reports ptyHelperNotBundled).
if ((!remote_only)) && ! python3 -I "$ROOT/runtime/root-pty/build.py"; then
  [[ $mode == release ]] && die "root-pty: libdsh-pty.so did not build"
  rm -rf "$ROOT/runtime/out-root-pty"
  echo "build-apk: building without libdsh-pty.so; interactive root PTY will be unavailable" >&2
fi

# Optional SDK checks on the finished APK.
android_build_tool() {
  local name=$1 extension=$2 sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
  command -v "$name" && return
  [[ -n $sdk ]] || sdk=$(sed -n 's/^sdk\.dir=//p' "$APP/android/local.properties" 2>/dev/null || true)
  [[ -n $sdk ]] || return 0
  ls -1d "$sdk"/build-tools/*/"$name"{,"$extension"} 2>/dev/null | sort -V | tail -n 1 || true
}
aapt2=$(android_build_tool aapt2 .exe)
[[ -n $aapt2 ]] || echo "build-apk: aapt2 not found; the APKs' versionCode won't be read back" >&2
apksigner=''
if [[ $mode == release && -s $APP/android/key.properties ]]; then
  apksigner=$(android_build_tool apksigner .bat)
  [[ -n $apksigner ]] || echo "build-apk: apksigner not found; skipping release signature verification" >&2
fi

built=()
for i in "${!flavors[@]}"; do
  f=${flavors[$i]}
  echo "→ ${commands[$i]% }"
  (cd "$APP" && eval "${commands[$i]}")
  apk="$OUT/app-$f-$mode.apk"
  [[ -f $apk ]] || die "$f: no APK at $apk"
  # A missing Flutter registrant crashes startup; renamed ONNX JNI classes crash calls.
  if [[ $mode == release ]]; then
    python3 -I "$ROOT/tooling/check_apk_jni.py" "$apk" || die "$f: check flutter pub get and proguard-rules.pro"
    ((companion)) && { python3 -I "$ROOT/tooling/companion_pack.py" check "$apk" || die "$f: companion pack"; }
  fi
  if [[ -n $aapt2 ]]; then
    badge=$("$aapt2" dump badging "$apk" 2>/dev/null | sed -n '/^package:/p' || true)
    [[ $badge == *"versionCode='$code'"* && $badge == *"versionName='$name'"* ]] ||
      die "$f: APK says ${badge:-nothing}; expected versionName '$name' versionCode '$code'"
    if ((remote_chat)); then
      # Inspect the merged APK: dependencies can contribute services and permissions.
      manifest=$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk") || die "$f: cannot inspect chat manifest"
      [[ $badge == *".chat'"* ]] || die "$f: expected a separate chat package"
      if grep -Ei 'BIND_ACCESSIBILITY_SERVICE|BIND_NOTIFICATION_LISTENER_SERVICE|FOREGROUND_SERVICE_MEDIA_PROJECTION|WRITE_SECURE_SETTINGS|SYSTEM_ALERT_WINDOW|REQUEST_INSTALL_PACKAGES|MANAGE_EXTERNAL_STORAGE|PACKAGE_USAGE_STATS|shizuku' <<<"$manifest"; then
        die "$f: unexpected device access in remote chat APK"
      fi
    fi
  fi
  if [[ -n $apksigner ]]; then
    # At the app's minSdk 26 apksigner skips the v1 signature some OEM installers still read.
    "$apksigner" verify --min-sdk-version 21 "$apk" || die "$f: release APK signature verification failed"
  fi
  if ((oem_active)); then
    oem_dest="$ROOT/dist/oem/$oem_domain_norm/$sdkwork_profile/$oem_surface"
    mkdir -p "$oem_dest"
    oem_apk="$oem_dest/${oem_domain_norm}-${name}-${f}-${mode}.apk"
    cp -f "$apk" "$oem_apk"
    node "$specs_root/tools/check-flutter-oem-artifact.mjs" --root "$ROOT" --artifact "$oem_apk" \
      --oem-domain "$oem_domain_norm" --surface "$oem_surface" --profile "$sdkwork_profile" \
      --json >"${oem_apk%.apk}.oem.json" \
      || { rm -f "${oem_apk%.apk}.oem.json"; die "$f: OEM artifact verification failed for $oem_apk (config: $oem_env_config)"; }
    built+=("$oem_apk")
  else
    built+=("$apk")
  fi
done

echo
echo "dsh-go $name ($code, $when)"
for apk in "${built[@]}"; do echo "  ${apk#"$ROOT/"}"; done
