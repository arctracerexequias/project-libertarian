#!/usr/bin/env bash
# Build the customer and provider apps concurrently (compatible with macOS Bash).
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: scripts/build-mobile.sh [android|ios|both] [options]

Build both ICHTHYS apps concurrently. Default: Android release APKs.

Options:
  --api-base-url URL          Gateway URL including /api/v1.
                             Defaults to API_BASE_URL; required for release.
  --debug                    Build debug artifacts (local HTTP is allowed).
  --profile                  Build profile artifacts.
  --release                  Build release artifacts (default; requires HTTPS).
  --android-format FORMAT    apk (default) or appbundle.
  --no-codesign              Build unsigned iOS .app bundles.
  --output-dir DIR           Copy finished artifacts to DIR/<run>/<app>/<platform>/<mode>/.
                             Relative paths start at your current working directory.
  -h, --help                 Show this help.

Environment:
  FLUTTER_BIN                Flutter executable name/path (default: flutter).
  API_BASE_URL               Default API URL; overridden by --api-base-url.

Examples:
  scripts/build-mobile.sh android --api-base-url https://api.example.com/api/v1
  scripts/build-mobile.sh android --debug --output-dir ./builds
  scripts/build-mobile.sh ios --no-codesign --api-base-url https://api.example.com/api/v1
  scripts/build-mobile.sh both --api-base-url https://api.example.com/api/v1

Android requires the Android SDK. iOS requires macOS, Xcode, and its Flutter
platform prerequisites. Signed iOS builds also need configured signing teams.
iOS output is an .app bundle; IPA export/distribution is a separate signing step.
Android APK builds also create Ichthys_<Customer|Provider>_v<version>-<mode>.apk
copies next to the standard Flutter APKs. Versions come from each pubspec.yaml.
HELP
}

fail() { printf 'Error: %s\n' "$*" >&2; exit 2; }
platform=android
mode=release
android_format=apk
api_url=${API_BASE_URL:-}
flutter_bin=${FLUTTER_BIN:-flutter}
no_codesign=false
output_dir=
output_run_dir=

if [[ $# -gt 0 ]]; then
  case "$1" in android|ios|both) platform=$1; shift ;; esac
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --api-base-url)
      [[ $# -ge 2 && -n "$2" ]] || fail '--api-base-url requires a URL'
      api_url=$2; shift 2 ;;
    --output-dir)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail '--output-dir requires a directory'
      output_dir=$2; shift 2 ;;
    --android-format)
      [[ $# -ge 2 ]] || fail '--android-format requires apk or appbundle'
      android_format=$2; shift 2 ;;
    --debug|--profile|--release) mode=${1#--}; shift ;;
    --no-codesign) no_codesign=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown argument: $1 (see --help)" ;;
  esac
done

case "$android_format" in apk|appbundle) ;; *) fail 'Android format must be apk or appbundle' ;; esac
if [[ "$platform" != android && "$(uname -s)" != Darwin ]]; then
  fail 'iOS builds require macOS and Xcode. Use android on this host.'
fi
if [[ "$platform" == android && "$no_codesign" == true ]]; then
  fail '--no-codesign applies only to ios or both'
fi
if [[ "$mode" == release && "$api_url" != https://* ]]; then
  fail 'Release builds require --api-base-url https://YOUR-HOST/api/v1 (or API_BASE_URL).'
fi
if [[ -n "$api_url" ]]; then
  case "$api_url" in http://*|https://*) ;; *) fail 'API URL must begin with http:// or https://' ;; esac
  [[ "$api_url" == */api/v1 ]] || fail 'API URL must end with /api/v1 (without a trailing slash)'
fi
command -v "$flutter_bin" >/dev/null 2>&1 || fail "Flutter executable not found: $flutter_bin"
# Resolve executable paths before changing into either application's directory.
flutter_bin=$(command -v "$flutter_bin")
if [[ "$flutter_bin" != /* ]]; then
  flutter_bin="$(cd "$(dirname "$flutter_bin")" && pwd)/$(basename "$flutter_bin")"
fi
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
run_id="$(date +%Y%m%d-%H%M%S)-$$"
log_dir="$repo_root/build/mobile-builds/$run_id"
mkdir -p "$log_dir"
if [[ -n "$output_dir" ]]; then
  mkdir -p "$output_dir" || fail "Cannot create output directory: $output_dir"
  output_dir=$(cd "$output_dir" && pwd)
  output_run_dir="$output_dir/$run_id"
  mkdir -p "$output_run_dir" || fail "Cannot create build run directory: $output_run_dir"
fi
apps=(customer_app provider_app)
case "$platform" in
  android) targets=(android) ;;
  ios) targets=(ios) ;;
  both) targets=(android ios) ;;
esac

# Resolve dependencies serially before starting compilers to reduce shared-cache
# contention. Flutter may still briefly serialize its SDK startup lock.
for app in "${apps[@]}"; do
  printf 'Resolving dependencies: %s\n' "$app"
  if ! (cd "$repo_root/mobile/$app" && "$flutter_bin" pub get) > "$log_dir/$app-pub-get.log" 2>&1; then
    printf 'Dependency resolution failed: %s\nLog: %s\n' "$app" "$log_dir/$app-pub-get.log" >&2
    exit 1
  fi
done

# Keep Flutter's app-<mode>.apk intact. Publish branded copies only after a
# successful build, so Gradle and Flutter continue finding their normal outputs.
name_apk_artifacts() {
  named_artifacts=()
  [[ "$target" == android && "$android_format" == apk ]] || return 0
  case "$app" in
    customer_app) app_role=Customer ;;
    provider_app) app_role=Provider ;;
    *) return 1 ;;
  esac
  app_version=$(awk '$1 == "version:" {gsub(/["\047]/, "", $2); print $2; exit}' "$repo_root/mobile/$app/pubspec.yaml")
  [[ "$app_version" =~ ^[0-9][0-9A-Za-z.+_-]*$ ]] || {
    printf 'Invalid or missing app version in %s/pubspec.yaml\n' "$app" >&2
    return 1
  }
  apk_dir="$repo_root/mobile/$app/build/app/outputs/flutter-apk"
  for artifact in "$apk_dir"/app*"-$mode.apk"; do
    [[ -f "$artifact" ]] || continue
    apk_basename=${artifact##*/}
    named_apk="$apk_dir/Ichthys_${app_role}_v${app_version}${apk_basename#app}"
    cp -p "$artifact" "$named_apk" || return 1
    named_artifacts+=("$named_apk")
    printf 'Named APK: %s\n' "$named_apk"
  done
  [[ ${#named_artifacts[@]} -gt 0 ]] || {
    printf 'No Flutter APK output found for %s (%s).\n' "$app" "$mode" >&2
    return 1
  }
}

# Collect deliverables without changing Flutter's shared build-dir configuration.
# A unique run directory prevents overwriting or mixing previous builds.
collect_artifacts() {
  [[ -n "$output_run_dir" ]] || return 0
  destination="$output_run_dir/$app/$target/$mode"
  if [[ "$target" == ios ]]; then
    artifacts=("$repo_root/mobile/$app/build/ios/iphoneos/"*.app)
  elif [[ "$android_format" == appbundle ]]; then
    artifacts=("$repo_root/mobile/$app/build/app/outputs/bundle/$mode/"*.aab)
  else
    artifacts=("${named_artifacts[@]}")
  fi
  found=false
  for artifact in "${artifacts[@]}"; do
    [[ -e "$artifact" ]] || continue
    found=true
    mkdir -p "$destination" || return 1
    # Preserve iOS bundle permissions and symlinks as well as regular files.
    cp -pPR "$artifact" "$destination/" || return 1
  done
  if [[ "$found" != true ]]; then
    printf 'No %s artifacts found for %s (%s).\n' "$target" "$app" "$mode" >&2
    return 1
  fi
  printf 'Collected: %s\n' "$destination"
}

build_app() (
  app=$1
  child_pid=
  trap 'if [[ -n "$child_pid" ]]; then kill "$child_pid" 2>/dev/null || true; wait "$child_pid" 2>/dev/null || true; fi; exit 130' INT TERM
  cd "$repo_root/mobile/$app"
  failed=0
  for target in "${targets[@]}"; do
    if [[ "$target" == android ]]; then
      command_args=(build "$android_format" "--$mode" --no-pub)
    else
      command_args=(build ios "--$mode" --no-pub)
      if [[ "$no_codesign" == true ]]; then command_args+=(--no-codesign); fi
    fi
    if [[ -n "$api_url" ]]; then command_args+=("--dart-define=API_BASE_URL=$api_url"); fi
    printf 'Building %s: %s (%s)\n' "$app" "$target" "$mode"
    "$flutter_bin" "${command_args[@]}" > "$log_dir/$app-$target.log" 2>&1 &
    child_pid=$!
    if wait "$child_pid"; then
      if { name_apk_artifacts && collect_artifacts; } >> "$log_dir/$app-$target.log" 2>&1; then
        printf 'PASS: %s / %s\n' "$app" "$target"
      else
        printf 'FAIL: publishing %s / %s — see %s\n' "$app" "$target" "$log_dir/$app-$target.log" >&2
        failed=1
      fi
    else
      printf 'FAIL: %s / %s — see %s\n' "$app" "$target" "$log_dir/$app-$target.log" >&2
      failed=1
    fi
    child_pid=
  done
  exit "$failed"
)

pids=()
cleanup() {
  trap - INT TERM
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  exit 130
}
trap cleanup INT TERM
for app in "${apps[@]}"; do
  build_app "$app" &
  pids+=("$!")
done

failed=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then failed=1; fi
done
trap - INT TERM
printf '\nBuild logs: %s\n' "$log_dir"
if [[ "$failed" != 0 ]]; then
  printf 'One or more builds failed. Check the logs above.\n' >&2
  exit 1
fi
printf 'Both apps built successfully. Output locations:\n'
for app in "${apps[@]}"; do
  for target in "${targets[@]}"; do
    if [[ -n "$output_run_dir" ]]; then
      printf '  %s/%s/%s/%s/\n' "$output_run_dir" "$app" "$target" "$mode"
    elif [[ "$target" == ios ]]; then
      printf '  %s/mobile/%s/build/ios/iphoneos/\n' "$repo_root" "$app"
    elif [[ "$android_format" == appbundle ]]; then
      printf '  %s/mobile/%s/build/app/outputs/bundle/%s/\n' "$repo_root" "$app" "$mode"
    else
      printf '  %s/mobile/%s/build/app/outputs/flutter-apk/\n' "$repo_root" "$app"
    fi
  done
done
