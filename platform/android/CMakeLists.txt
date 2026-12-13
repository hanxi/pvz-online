cmake_minimum_required(VERSION 3.22)
project(pvz_android LANGUAGES C CXX)

get_filename_component(ROOT "../.." ABSOLUTE)
set(SOLUNA "${ROOT}/3rd/soluna" CACHE PATH "Patched Soluna source tree")
set(HOST_LUA "${ROOT}/build/bin/lua" CACHE FILEPATH "Host Lua matching Soluna")
set(SHDC "${SOLUNA}/bin/sokol-tools-bin/bin/linux/sokol-shdc" CACHE FILEPATH "Host sokol-shdc")
set(THIRD "${SOLUNA}/3rd")
set(GENERATED "${CMAKE_CURRENT_BINARY_DIR}/generated")
file(MAKE_DIRECTORY "${GENERATED}")
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 20)

set(HEADERS)
foreach(dir IN ITEMS "${THIRD}/ltask/service" "${THIRD}/ltask/lualib"
        "${SOLUNA}/src/service" "${SOLUNA}/src/lualib" "${SOLUNA}/src/material" "${SOLUNA}/src/data")
    file(GLOB inputs CONFIGURE_DEPENDS "${dir}/*.lua" "${dir}/*.dl")
    foreach(input IN LISTS inputs)
        get_filename_component(name "${input}" NAME)
        if(name MATCHES "\\.lua$")
            set(generator "${SOLUNA}/script/lua2c.lua")
        else()
            set(generator "${SOLUNA}/script/datalist2c.lua")
        endif()
        set(header "${GENERATED}/${name}.h")
        add_custom_command(OUTPUT "${header}"
            COMMAND "${HOST_LUA}" "${generator}" "${input}" "${header}"
            DEPENDS "${input}" "${generator}" "${HOST_LUA}" VERBATIM)
        list(APPEND HEADERS "${header}")
    endforeach()
endforeach()

file(GLOB shaders CONFIGURE_DEPENDS "${SOLUNA}/src/*.glsl")
list(APPEND shaders "${ROOT}/clibs/pvzmat/perspective_quad.glsl")
foreach(input IN LISTS shaders)
    get_filename_component(name "${input}" NAME)
    set(header "${GENERATED}/${name}.h")
    add_custom_command(OUTPUT "${header}"
        COMMAND "${SHDC}" --input "${input}" --output "${header}" --slang glsl310es --format sokol
        DEPENDS "${input}" "${SHDC}" VERBATIM)
    list(APPEND HEADERS "${header}")
endforeach()
add_custom_target(generate_headers DEPENDS ${HEADERS})

file(GLOB soluna_sources CONFIGURE_DEPENDS "${SOLUNA}/src/*.c")
file(GLOB ltask_sources CONFIGURE_DEPENDS "${THIRD}/ltask/src/*.c")
file(GLOB yoga_sources CONFIGURE_DEPENDS "${THIRD}/yoga/yoga/*.cpp" "${THIRD}/yoga/yoga/*/*.cpp")
file(GLOB zlib_sources CONFIGURE_DEPENDS "${THIRD}/zlib/*.c")
list(FILTER zlib_sources EXCLUDE REGEX "/gz[^/]*\\.c$")

add_library(soluna SHARED host.c ${soluna_sources} ${ltask_sources} ${yoga_sources} ${zlib_sources}
    "${THIRD}/lua/onelua.c" "${THIRD}/datalist/datalist.c" "${THIRD}/miniaudio/extras/stb_vorbis.c"
    "${THIRD}/zlib/contrib/minizip/ioapi.c" "${THIRD}/zlib/contrib/minizip/unzip.c"
    "${THIRD}/zlib/contrib/minizip/zip.c" "${SOLUNA}/extlua/extlua_impl.c" "${SOLUNA}/extlua/materialapi_impl.c")
# package.cpath 查找 lib?.so，入口库不能被 Lua 当成 soluna.* 的 C 模块。
set_target_properties(soluna PROPERTIES OUTPUT_NAME pvzengine)
add_dependencies(soluna generate_headers)
target_include_directories(soluna PRIVATE "${GENERATED}" "${SOLUNA}" "${SOLUNA}/src" "${SOLUNA}/extlua"
    "${THIRD}" "${THIRD}/lua" "${THIRD}/yoga" "${THIRD}/zlib" "${THIRD}/miniaudio")
target_compile_definitions(soluna PRIVATE LTASK_EXTERNAL_OPENLIBS=soluna_openlibs LUA_USE_DLOPEN)
set_source_files_properties("${THIRD}/lua/onelua.c" PROPERTIES COMPILE_DEFINITIONS MAKE_LIB)
target_link_libraries(soluna PRIVATE android log EGL GLESv3 dl m)

add_library(pvzmat SHARED "${ROOT}/clibs/pvzmat/pvz_material.c" "${SOLUNA}/extlua/materialapi.c"
    "${SOLUNA}/extlua/extlua.c")
add_dependencies(pvzmat generate_headers)
target_include_directories(pvzmat PRIVATE "${GENERATED}" "${THIRD}" "${THIRD}/lua" "${SOLUNA}/extlua")

add_library(lsocket SHARED "${ROOT}/clibs/lsocket/lsocket_extlua.c" "${ROOT}/3rd/lsocket/lsocket.c"
    "${SOLUNA}/extlua/extlua.c")
target_include_directories(lsocket PRIVATE "${THIRD}/lua" "${ROOT}/3rd/lsocket")

file(GLOB mbedtls_sources CONFIGURE_DEPENDS "${ROOT}/3rd/mbedtls/library/*.c")
add_library(tls SHARED "${ROOT}/clibs/tls/tls.c" "${ROOT}/clibs/tls/tls_extlua.c" ${mbedtls_sources}
    "${SOLUNA}/extlua/extlua.c")
target_include_directories(tls PRIVATE "${THIRD}/lua" "${ROOT}/3rd/mbedtls/include")
