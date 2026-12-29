#!/usr/bin/env bash
set -euo pipefail

# Manual BoldBI Docker Build & Push Script
# Run this script from the directory where BoldBI*.zip is downloaded
# and where boldbi-ci/ has been cloned.

usage() {
  cat <<EOF
Usage: $0 [OPTIONS]

Options:
  -t, --tag <tag>          Docker image tag (default: latest)
  -e, --env <env>          Environment: dev | production (default: dev)
  -a, --target <target>    Build target: amd64 | arm64 | multiarch (default: amd64)
  -h, --help               Show this help message

Environment variables (optional):
  DOCKER_USERNAME          Docker Hub username (if not already logged in)
  DOCKER_PASSWORD          Docker Hub password/token

Examples:
  $0 --tag 10.1.0 --env dev --target amd64
  $0 --tag 10.1.0 --env dev --target arm64
  $0 --tag 10.1.0 --env production --target multiarch
EOF
  exit 1
}

IMAGE_TAG="latest"
ENVIRONMENT="dev"
BUILD_TARGET="amd64"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--tag)     IMAGE_TAG="$2"; shift 2 ;;
    -e|--env)     ENVIRONMENT="$2"; shift 2 ;;
    -a|--target)  BUILD_TARGET="$2"; shift 2 ;;
    -h|--help)    usage ;;
    *)            echo "Unknown option: $1"; usage ;;
  esac
done

# Validate image tag
if [[ ! "$IMAGE_TAG" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$ ]]; then
  echo "ERROR: Invalid Docker image tag: $IMAGE_TAG"
  exit 1
fi

# Validate environment
case "$ENVIRONMENT" in
  dev)        REPOSITORY="syncfusion/dev-bold" ;;
  production) REPOSITORY="syncfusion/bold" ;;
  *)          echo "ERROR: Invalid environment '$ENVIRONMENT'. Use 'dev' or 'production'."; exit 1 ;;
esac

# Validate build target
case "$BUILD_TARGET" in
  amd64|arm64|multiarch) ;;
  *) echo "ERROR: Invalid target '$BUILD_TARGET'. Use 'amd64', 'arm64', or 'multiarch'."; exit 1 ;;
esac

WORK_DIR="$(pwd)"
BUILDER_NAME="boldbi-manual-builder"

echo "=========================================="
echo " BoldBI Manual Docker Build"
echo "=========================================="
echo " Working Dir : $WORK_DIR"
echo " Repository  : $REPOSITORY"
echo " Image Tag   : $IMAGE_TAG"
echo " Target Arch : $BUILD_TARGET"
echo "=========================================="

# Check boldbi-ci exists (must be cloned manually under Nebula VPN)
if [ ! -d "$WORK_DIR/boldbi-ci/installscripts/jenkins-ci/kubernetes" ]; then
  echo "ERROR: 'boldbi-ci' repo not found in $WORK_DIR"
  echo "Please connect to Nebula VPN and clone it here first:"
  echo "  git clone -b <branch> https://gitea.syncfusion.com/bold-bi/boldbi-ci"
  exit 1
fi

# Check BoldBI zip exists
shopt -s nullglob
ZIP_FILES=("$WORK_DIR"/BoldBI*.zip)
shopt -u nullglob
if [ ${#ZIP_FILES[@]} -eq 0 ]; then
  echo "ERROR: No BoldBI*.zip file found in $WORK_DIR"
  exit 1
fi

# Check required tools
for cmd in docker unzip; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: '$cmd' is required but not installed."
    exit 1
  fi
done

# Extract BoldBI package
echo "Extracting ${ZIP_FILES[0]}..."
unzip -q -o "${ZIP_FILES[0]}" -d "$WORK_DIR"

if [ -d "$WORK_DIR/BoldBIServer-Linux" ]; then
  TARGET_DIR="$WORK_DIR/BoldBIServer-Linux"
elif [ -d "$WORK_DIR/BoldBIEnterpriseEdition-Linux" ]; then
  TARGET_DIR="$WORK_DIR/BoldBIEnterpriseEdition-Linux"
else
  echo "ERROR: Extracted package folder (BoldBIServer-Linux or BoldBIEnterpriseEdition-Linux) not found."
  exit 1
fi
echo "Detected Target Directory: $TARGET_DIR"

# Prepare Application and Dockerfiles
K8S="$WORK_DIR/boldbi-ci/installscripts/jenkins-ci/kubernetes"

mkdir -p "$TARGET_DIR/application/idp/web/appdatafiles"
mkdir -p "$TARGET_DIR/application/idp/api/appdatafiles"
mkdir -p "$TARGET_DIR/application/idp/ums/appdatafiles"

for d in web api ums; do
  cp -r "$TARGET_DIR/application/utilities/installutils" \
        "$TARGET_DIR/application/idp/$d/appdatafiles/installutils"
done

cp -r "$K8S/shell_scripts/id_web/"*   "$TARGET_DIR/application/idp/web/"
cp -r "$K8S/shell_scripts/id_ums/"*   "$TARGET_DIR/application/idp/ums/"
cp -r "$K8S/shell_scripts/id_api/"*   "$TARGET_DIR/application/idp/api/"
cp -r "$K8S/shell_scripts/designer/"* "$TARGET_DIR/application/bi/dataservice/"
cp -r "$K8S/shell_scripts/bi_api/"*   "$TARGET_DIR/application/bi/api/"
cp -r "$K8S/shell_scripts/bi_jobs/"*  "$TARGET_DIR/application/bi/jobs/"
cp -r "$K8S/shell_scripts/bi_web/"*   "$TARGET_DIR/application/bi/web/"
cp -r "$K8S/shell_scripts/bold_ai/"*  "$TARGET_DIR/application/ai/aiservice/"
cp -r "$K8S/shell_scripts/bold_mcp/"* "$TARGET_DIR/application/ai/mcpservice/"
cp -r "$K8S/shell_scripts/bold_etl/"* "$TARGET_DIR/application/etl/etlservice/"
cp "$TARGET_DIR/application/app_data/configuration/product.json" "$TARGET_DIR/application/idp/api/"
cp "$TARGET_DIR/application/app_data/configuration/product.json" "$TARGET_DIR/application/idp/ums/"

cp -r "$TARGET_DIR/application/app_data/"* \
      "$TARGET_DIR/application/idp/web/appdatafiles/installutils/app_data/"

unzip -q -o "$TARGET_DIR/clientlibrary/clientlibrary.zip" \
            -d "$TARGET_DIR/application/bi/dataservice/optional-libs"

ubuntuDir="$K8S/dockerfiles/debian/"
arm64Dir="$K8S/dockerfiles/debian-arm64/"
manifestDir="$K8S/dockerfiles/manifest/"

for txtFile in "$arm64Dir"*.txt; do
  [ -f "$txtFile" ] || continue
  imageName=$(basename "$txtFile" | sed 's/^[^-]*-//' | sed 's/\.txt$//')
  cp "$txtFile" "$TARGET_DIR/${imageName}.Dockerfile"
  cp "$txtFile" "$TARGET_DIR/${imageName}-arm64.Dockerfile" || true
done
for txtFile in "$ubuntuDir"*.txt; do
  [ -f "$txtFile" ] || continue
  imageName=$(basename "$txtFile" | sed 's/^[^-]*-//' | sed 's/\.txt$//')
  cp "$txtFile" "$TARGET_DIR/${imageName}-amd64.Dockerfile"
done
for txtFile in "$manifestDir"*.txt; do
  [ -f "$txtFile" ] || continue
  imageName=$(basename "$txtFile" | sed 's/^[^-]*-//' | sed 's/\.txt$//')
  cp "$txtFile" "$TARGET_DIR/${imageName}-manifest.Dockerfile"
done

echo "Dockerfiles prepared in $TARGET_DIR:"
ls -1 "$TARGET_DIR"/*.Dockerfile

# Docker Login
if [ -n "${DOCKER_USERNAME:-}" ] && [ -n "${DOCKER_PASSWORD:-}" ]; then
  echo "$DOCKER_PASSWORD" | docker login -u "$DOCKER_USERNAME" --password-stdin
else
  echo "Using existing Docker login (or run 'docker login' if push fails)..."
fi

# Setup QEMU for arm64 / multiarch on amd64 host
HOST_ARCH=$(uname -m)
if [ "$HOST_ARCH" = "x86_64" ] && { [ "$BUILD_TARGET" = "arm64" ] || [ "$BUILD_TARGET" = "multiarch" ]; }; then
  echo "Registering QEMU binfmt for ARM64 emulation on x86_64 host..."
  docker run --privileged --rm tonistiigi/binfmt --install arm64
fi

# Setup Buildx Builder
docker buildx rm "$BUILDER_NAME" 2>/dev/null || true
docker buildx create --name "$BUILDER_NAME" --driver docker-container --use
docker buildx inspect --bootstrap

cleanup() {
  echo "Cleaning up buildx builder..."
  docker buildx rm "$BUILDER_NAME" 2>/dev/null || true
}
trap cleanup EXIT

cd "$TARGET_DIR"

build_push() {
  local platform="$1" file="$2" image="$3"
  echo "=== Building & Pushing $image [$platform] using $file ==="
  docker buildx build \
    --builder "$BUILDER_NAME" \
    --platform "$platform" \
    --push \
    -t "$image" \
    -f "$file" .
}

require_file() {
  [ -f "$1" ] || { echo "ERROR: Required Dockerfile not found: $1"; exit 1; }
}

build_image() {
  local imgName="$1"
  local base="$2"
  local fullImage="${imgName}:${IMAGE_TAG}"
  local F_MANIFEST="${base}-manifest.Dockerfile"
  local F_AMD="${base}-amd64.Dockerfile"

  local F_ARM=""
  if [ -f "${base}-arm64.Dockerfile" ]; then
    F_ARM="${base}-arm64.Dockerfile"
  elif [ -f "${base}.Dockerfile" ]; then
    F_ARM="${base}.Dockerfile"
  fi

  case "$BUILD_TARGET" in
    amd64)
      require_file "$F_AMD"
      build_push linux/amd64 "$F_AMD" "${fullImage}_amd64"
      ;;
    arm64)
      if [ -z "$F_ARM" ]; then
        echo "ERROR: Required ARM64 Dockerfile not found for ${base}"
        exit 1
      fi
      build_push linux/arm64 "$F_ARM" "${fullImage}_arm64"
      ;;
    multiarch)
      if [ -f "$F_MANIFEST" ]; then
        echo "$F_MANIFEST found - executing single multi-arch build"
        build_push linux/amd64,linux/arm64 "$F_MANIFEST" "$fullImage"
      else
        require_file "$F_AMD"
        if [ -z "$F_ARM" ]; then
          echo "ERROR: Required ARM64 Dockerfile not found for ${base}"
          exit 1
        fi
        build_push linux/amd64 "$F_AMD" "${fullImage}_amd64"
        build_push linux/arm64 "$F_ARM" "${fullImage}_arm64"
        docker buildx imagetools create -t "$fullImage" "${fullImage}_amd64" "${fullImage}_arm64"
        echo "Manifest created: $fullImage"
      fi
      ;;
  esac
}

# Build & Push all 10 images
build_image "${REPOSITORY}-identity"       "identity"
build_image "${REPOSITORY}-identity-api"   "identity-api"
build_image "${REPOSITORY}-ums"            "ums"
build_image "${REPOSITORY}bi-server"       "server"
build_image "${REPOSITORY}bi-server-api"   "server-api"
build_image "${REPOSITORY}bi-server-jobs"  "server-jobs"
build_image "${REPOSITORY}bi-designer"     "designer"
build_image "${REPOSITORY}-etl"            "etl"
build_image "${REPOSITORY}-ai"             "ai"
build_image "${REPOSITORY}bi-mcp-server"   "mcp"

# Verify pushed images
echo "=== Verifying pushed images ==="
inspect_has() {
  local image="$1"; shift
  local out
  out=$(docker buildx imagetools inspect "$image") || { echo "Cannot inspect $image"; exit 1; }
  for arch in "$@"; do
    echo "$out" | grep -q "linux/$arch" || { echo "Missing $arch in $image"; exit 1; }
  done
  echo "OK ($*): $image"
}

check_image() {
  local baseName="$1"
  case "$BUILD_TARGET" in
    multiarch) inspect_has "${baseName}:${IMAGE_TAG}" amd64 arm64 ;;
    amd64)     inspect_has "${baseName}:${IMAGE_TAG}_amd64" amd64 ;;
    arm64)     inspect_has "${baseName}:${IMAGE_TAG}_arm64" arm64 ;;
  esac
}

check_image "${REPOSITORY}-identity"
check_image "${REPOSITORY}-identity-api"
check_image "${REPOSITORY}-ums"
check_image "${REPOSITORY}bi-server"
check_image "${REPOSITORY}bi-server-api"
check_image "${REPOSITORY}bi-server-jobs"
check_image "${REPOSITORY}bi-designer"
check_image "${REPOSITORY}-etl"
check_image "${REPOSITORY}-ai"
check_image "${REPOSITORY}bi-mcp-server"

echo "All images built, pushed, and verified successfully!"
