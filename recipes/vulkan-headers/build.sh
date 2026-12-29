#!/bin/sh
# Install the Khronos Vulkan headers and a CMake package pointing at the
# Astia sysroot's lib/include directory.
set -eu

: "${SOURCE:?}" "${WORK:?}" "${VERSION:?}"

out=$WORK/out
mkdir -p "$out/lib/include" "$out/lib/cmake/VulkanHeaders"

cp -R "$SOURCE/include/vulkan" "$out/lib/include/"
cp -R "$SOURCE/include/vk_video" "$out/lib/include/"

cat >"$out/lib/cmake/VulkanHeaders/VulkanHeadersConfig.cmake" <<EOF
add_library(Vulkan::Headers INTERFACE IMPORTED)
set_target_properties(Vulkan::Headers PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "\${CMAKE_CURRENT_LIST_DIR}/../../include")
set(VulkanHeaders_VERSION "$VERSION")
EOF

cat >"$out/lib/cmake/VulkanHeaders/VulkanHeadersConfigVersion.cmake" <<EOF
set(PACKAGE_VERSION "$VERSION")
if(PACKAGE_VERSION VERSION_LESS PACKAGE_FIND_VERSION)
  set(PACKAGE_VERSION_COMPATIBLE FALSE)
else()
  set(PACKAGE_VERSION_COMPATIBLE TRUE)
  if(PACKAGE_FIND_VERSION STREQUAL PACKAGE_VERSION)
    set(PACKAGE_VERSION_EXACT TRUE)
  endif()
endif()
EOF

test -f "$out/lib/include/vulkan/vulkan.h"
test -f "$out/lib/include/vulkan/vulkan_core.h"
test -f "$out/lib/include/vk_video/vulkan_video_codec_h264std.h" 2>/dev/null || true
echo "vulkan-headers: installed $VERSION"
