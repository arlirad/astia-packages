#!/bin/sh
set -eu

: "${SOURCE:?}" "${WORK:?}" "${PREFIX:?}"

kernel=$WORK/kernel
mkdir -p "$kernel/include" "$kernel/cmake"
cp -R "$PREFIX/lib/include/astia" "$kernel/include/astia"

cat >"$kernel/cmake/AstiaCompile.cmake" <<'CMAKE'
if(DEFINED ASTIA_COMPILE_CMAKE_INCLUDED)
    return()
endif()
set(ASTIA_COMPILE_CMAKE_INCLUDED TRUE)

function(astia_add_module_object)
    cmake_parse_arguments(M "" "OUTPUT;SOURCE;COMMENT" "COMPILE_OPTIONS;DEPENDS" ${ARGN})
    if(NOT M_OUTPUT OR NOT M_SOURCE)
        message(FATAL_ERROR "astia_add_module_object requires OUTPUT and SOURCE")
    endif()
    add_custom_command(
            OUTPUT "${M_OUTPUT}"
            COMMAND ${CMAKE_CXX_COMPILER} ${M_COMPILE_OPTIONS}
                    -mno-sse -mno-mmx -fno-sanitize=all
                    -c "${M_SOURCE}" -o "${M_OUTPUT}"
            DEPENDS "${M_SOURCE}" ${M_DEPENDS}
            COMMENT "${M_COMMENT}"
            VERBATIM)
endfunction()

function(astia_add_host_unit)
    cmake_parse_arguments(U "" "OUTPUT;COMMENT" "COMPILE_OPTIONS;SOURCES;LINK_OPTIONS;DEPENDS" ${ARGN})
    if(U_OUTPUT)
        add_custom_command(OUTPUT "${U_OUTPUT}"
                COMMAND ${CMAKE_COMMAND} -E true
                COMMENT "${U_COMMENT}"
                VERBATIM)
    endif()
endfunction()
CMAKE

cat >"$kernel/cmake/AstiaCTest.cmake" <<'CMAKE'
function(astia_add_test_label)
endfunction()
CMAKE

out=$WORK/out
ASTIA_KERNEL_SOURCE_DIR="$kernel" \
    ASTIA_WIFI_INCLUDE_DIR="$PREFIX/lib/include/astia/wifi" \
    AR9271_BUILD="$out" \
    CXX="${CXX:-${CLANG:-clang++}}" LD="${LD:-ld.lld}" \
    sh "$SOURCE/build.sh"

cp "$out/ar9271.km" "$WORK/ar9271.km"
