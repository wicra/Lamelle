# Headless build of ElegooSlicer's engine (libslic3r) plus a small C API, for phones and tests.
#
#   -DELEGOO_DIR=<ElegooSlicer sources>   checked out by scripts/fetch-engine.sh
#   -DCMAKE_PREFIX_PATH=<deps prefix>     produced by scripts/build-deps.sh
cmake_minimum_required(VERSION 3.22)
project(slicer_engine C CXX)
if (IOS)
    enable_language(OBJCXX)
endif ()

set(ELEGOO_DIR "" CACHE PATH "ElegooSlicer source tree")
if (NOT EXISTS "${ELEGOO_DIR}/src/libslic3r/CMakeLists.txt")
    message(FATAL_ERROR "Set -DELEGOO_DIR to the ElegooSlicer sources (scripts/fetch-engine.sh)")
endif ()
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(BUILD_SHARED_LIBS OFF)
set(BUILD_TESTING OFF)
option(ENGINE_STEP "Read STEP files, with OpenCASCADE" ON)
if (NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif ()
if (ANDROID)
    set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
    set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
    set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
endif ()

add_compile_options(
    -fsigned-char       # same as upstream: ARM defaults to unsigned char
    -ffp-contract=off   # no fused multiply-add on ARM: keeps results identical to the PC build
    -ffunction-sections -fdata-sections -fvisibility=hidden
    $<$<COMPILE_LANGUAGE:CXX>:-Wno-deprecated-declarations> -w)
add_compile_definitions(
    NDEBUG UNICODE _UNICODE BBL_RELEASE_TO_PUBLIC=1 GIT_COMMIT_HASH="mobile"
    CGAL_DISABLE_GMP=1 CGAL_HEADER_ONLY=1)

# Rebuilding the engine takes a long time: reuse previous results when ccache is installed.
find_program(CCACHE_PROGRAM ccache)
if (CCACHE_PROGRAM)
    set(_ccache ${CMAKE_COMMAND} -E env CCACHE_SLOPPINESS=pch_defines,time_macros,include_file_mtime,include_file_ctime ${CCACHE_PROGRAM})
    set(CMAKE_C_COMPILER_LAUNCHER ${_ccache})
    set(CMAKE_CXX_COMPILER_LAUNCHER ${_ccache})
    if (CMAKE_CXX_COMPILER_ID MATCHES Clang)
        add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:SHELL:-Xclang -fno-pch-timestamp>")
    endif ()
endif ()

# Upstream sources are never modified in place: the few files that need a change are patched in the build folder.
function(patched_copy from to patch)
    set(patch "${CMAKE_CURRENT_SOURCE_DIR}/${patch}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${patch}")
    file(SHA256 "${patch}" hash)
    if (EXISTS "${to}/.patched-${hash}")
        return ()
    endif ()
    file(REMOVE_RECURSE "${to}")
    if (IS_DIRECTORY "${from}")
        string(APPEND from "/") # what is in it
    endif ()
    file(COPY "${from}" DESTINATION "${to}")
    execute_process(COMMAND patch -p1 --quiet --input "${patch}" WORKING_DIRECTORY "${to}" COMMAND_ERROR_IS_FATAL ANY)
    file(TOUCH "${to}/.patched-${hash}")
endfunction()

include("${ELEGOO_DIR}/version.inc")
list(APPEND CMAKE_MODULE_PATH "${ELEGOO_DIR}/cmake/modules")

find_package(Threads REQUIRED)
find_package(Boost 1.84 REQUIRED CONFIG COMPONENTS system filesystem thread log log_setup locale regex chrono atomic date_time iostreams program_options nowide)
find_package(TBB REQUIRED CONFIG)
find_package(Eigen3 REQUIRED CONFIG)
find_package(NLopt REQUIRED CONFIG)
if (ENGINE_STEP)
    find_package(OpenCASCADE REQUIRED CONFIG)
endif ()
find_path(DEPS_INCLUDE_DIR cereal/cereal.hpp REQUIRED)
find_library(PNG_LIB NAMES png16 png REQUIRED)
find_library(JPEG_LIB NAMES jpeg REQUIRED)
find_library(DRACO_LIB NAMES draco REQUIRED)
find_library(NOISE_LIB NAMES libnoise_static noise_static noise REQUIRED)
get_filename_component(DEPS_LIB_DIR "${PNG_LIB}" DIRECTORY)
set(ZLIB_LIB "${DEPS_LIB_DIR}/libz.a")

add_library(boost_headeronly INTERFACE)
target_link_libraries(boost_headeronly INTERFACE Boost::headers)
add_library(boost_libs INTERFACE)
target_link_libraries(boost_libs INTERFACE boost_headeronly Boost::system Boost::filesystem Boost::thread Boost::log
    Boost::log_setup Boost::locale Boost::regex Boost::chrono Boost::atomic Boost::date_time Boost::iostreams
    Boost::program_options Boost::nowide)
if (NOT TARGET Boost::boost)
    add_library(Boost::boost ALIAS boost_headeronly)
endif ()
if (NOT TARGET NLopt::nlopt)
    add_library(NLopt::nlopt INTERFACE IMPORTED)
    set_target_properties(NLopt::nlopt PROPERTIES INTERFACE_LINK_LIBRARIES "${NLOPT_LIBRARIES}" INTERFACE_INCLUDE_DIRECTORIES "${NLOPT_INCLUDE_DIRS}")
endif ()

# ---- Third-party code bundled with ElegooSlicer --------------------------------------------------
# libnest2d and admesh use libslic3r headers; upstream expresses it as a link to this target.
add_library(libslic3r INTERFACE)
target_include_directories(libslic3r INTERFACE "${CMAKE_BINARY_DIR}/generated" "${ELEGOO_DIR}/src"
    "${ELEGOO_DIR}/deps_src" "${DEPS_INCLUDE_DIR}")
target_link_libraries(libslic3r INTERFACE Eigen3::Eigen TBB::tbb)
# Must win over the header of the same name in CGAL.
include_directories(BEFORE "${CMAKE_CURRENT_SOURCE_DIR}/shims/cgal")

set(MCUT_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(MCUT_BUILD_TUTORIALS OFF CACHE BOOL "" FORCE)
set(MCUT_BUILD_DOCUMENTATION OFF CACHE BOOL "" FORCE)
foreach (dep agg ankerl earcut fast_float nanosvg nlohmann admesh clipper clipper2 expat glu-libtess libigl libnest2d mcut miniz qhull qoi semver)
    add_subdirectory("${ELEGOO_DIR}/deps_src/${dep}" "${CMAKE_BINARY_DIR}/deps_src/${dep}" EXCLUDE_FROM_ALL)
endforeach ()

target_link_libraries(admesh PRIVATE libslic3r)
target_link_libraries(clipper PRIVATE libslic3r)

# ---- libslic3r -------------------------------------------------------------------------------------
# Take the source list from upstream so new files are picked up when the engine is upgraded.
set(S "${ELEGOO_DIR}/src/libslic3r")
file(READ "${S}/CMakeLists.txt" _upstream)
string(REGEX MATCH "set\\(lisbslic3r_sources[^)]*\\)" _block "${_upstream}")
string(REGEX MATCHALL "[A-Za-z0-9_/]+\\.(cpp|c)" _names "${_block}")
if (NOT _names)
    message(FATAL_ERROR "Could not read the libslic3r source list")
endif ()
list(REMOVE_ITEM _names SLA/SupportTreeIGL.cpp SLA/Hollowing.cpp ObjColorUtils.cpp GCodeSender.cpp
    Format/STEP.cpp Format/svg.cpp Shape/TextShape.cpp)
set(_sources "")
foreach (n ${_names})
    list(APPEND _sources "${S}/${n}")
endforeach ()

set(ORCA_CHECK_GCODE_PLACEHOLDERS 0)
set(ELEGOO_ENABLE_DEBUG_OUTPUT 0)
set(ELEGOO_INTERNAL_TESTING 0)
configure_file("${S}/libslic3r_version.h.in" "${CMAKE_BINARY_DIR}/generated/libslic3r_version.h" @ONLY)

set(_engine_includes
    "${CMAKE_BINARY_DIR}/generated" "${ELEGOO_DIR}/src" "${S}" "${ELEGOO_DIR}/deps_src"
    "${CMAKE_CURRENT_SOURCE_DIR}/shims" "${CMAKE_CURRENT_SOURCE_DIR}/shims/occt")

# What upstream adds on a Mac, and two headers that only a Mac has.
if (IOS)
    list(APPEND _sources "${S}/MacUtils.mm" "${S}/Format/ModelIO.mm")
    set_source_files_properties("${S}/MacUtils.mm" "${S}/Format/ModelIO.mm" PROPERTIES COMPILE_OPTIONS -fobjc-arc)
    list(APPEND _engine_includes "${CMAKE_CURRENT_SOURCE_DIR}/shims/ios")
endif ()

# CGAL needs strict rounding, the rest must not inherit it.
patched_copy("${S}/CutSurface.cpp" "${CMAKE_BINARY_DIR}/generated/cut-surface" patches/cut-surface.patch)
add_library(slic3r_cgal STATIC "${CMAKE_BINARY_DIR}/generated/cut-surface/CutSurface.cpp" ${S}/IntersectionPoints.cpp ${S}/MeshBoolean.cpp ${S}/TryCatchSignal.cpp ${S}/Triangulation.cpp)
target_compile_options(slic3r_cgal PRIVATE -frounding-math)
target_include_directories(slic3r_cgal PRIVATE ${_engine_includes} "${DEPS_INCLUDE_DIR}")
target_link_libraries(slic3r_cgal PUBLIC admesh libigl mcut boost_libs Eigen3::Eigen TBB::tbb)

# Model.hpp includes OpenCASCADE's headers everywhere, but only two files use them: the others see shims/occt.
if (ENGINE_STEP)
    list(REMOVE_ITEM _sources "${S}/Model.cpp")
    patched_copy("${S}/Format/STEP.cpp" "${CMAKE_BINARY_DIR}/generated/step-progress" patches/step-progress.patch)
    set_source_files_properties("${CMAKE_BINARY_DIR}/generated/step-progress/STEP.cpp" PROPERTIES INCLUDE_DIRECTORIES "${S}/Format")
    add_library(slic3r_step STATIC "${S}/Model.cpp" "${CMAKE_BINARY_DIR}/generated/step-progress/STEP.cpp")
    target_compile_definitions(slic3r_step PRIVATE USE_TBB TBB_USE_CAPTURED_EXCEPTION=0)
    target_include_directories(slic3r_step BEFORE PRIVATE ${OpenCASCADE_INCLUDE_DIR} ${_engine_includes} "${DEPS_INCLUDE_DIR}")
    # A static OpenCASCADE does not tell which of its libraries needs which. The linker of Apple does not mind.
    set(_occt ${OpenCASCADE_LIBRARIES})
    if (NOT APPLE)
        set(_occt -Wl,--start-group ${OpenCASCADE_LIBRARIES} -Wl,--end-group)
    endif ()
    target_link_libraries(slic3r_step PUBLIC ${_occt} PRIVATE admesh libigl mcut miniz boost_libs clipper Clipper2 semver nlohmann_json Eigen3::Eigen TBB::tbb)
    set_source_files_properties(src/desktop_only.cpp PROPERTIES COMPILE_DEFINITIONS ENGINE_WITH_STEP)
endif ()

list(REMOVE_ITEM _sources "${S}/GCode/GCodeProcessor.cpp" "${S}/GCode.cpp" "${S}/FaceDetector.cpp" "${S}/TriangleSelector.cpp" "${S}/MultiMaterialSegmentation.cpp"
    "${S}/Fill/FillBase.cpp" "${S}/PrintObjectSlice.cpp")
patched_copy("${S}/MultiMaterialSegmentation.cpp" "${CMAKE_BINARY_DIR}/generated/color-regions" patches/color-regions.patch)
patched_copy("${S}/TriangleSelector.cpp" "${CMAKE_BINARY_DIR}/generated/triangle-selector" patches/triangle-selector.patch)
patched_copy("${S}/FaceDetector.cpp" "${CMAKE_BINARY_DIR}/generated/face-detector" patches/face-detector.patch)
patched_copy("${S}/GCode.cpp" "${CMAKE_BINARY_DIR}/generated/gcode-export" patches/gcode-export.patch)
patched_copy("${S}/GCode/GCodeProcessor.cpp" "${CMAKE_BINARY_DIR}/generated/gcode-processor" patches/gcode-processor.patch)
patched_copy("${S}/PrintObjectSlice.cpp" "${CMAKE_BINARY_DIR}/generated/first-layer" patches/first-layer.patch)
patched_copy("${S}/Fill/FillBase.cpp" "${CMAKE_BINARY_DIR}/generated/support-arches" patches/support-arches.patch)
set_source_files_properties("${CMAKE_BINARY_DIR}/generated/support-arches/FillBase.cpp" PROPERTIES INCLUDE_DIRECTORIES "${S}/Fill")
set(_reader "${CMAKE_BINARY_DIR}/generated/gcode-processor/GCodeProcessor.cpp")
set_source_files_properties("${_reader}" PROPERTIES INCLUDE_DIRECTORIES "${S}/GCode")

add_library(slic3r STATIC ${_sources} "${_reader}" "${CMAKE_BINARY_DIR}/generated/gcode-export/GCode.cpp" "${CMAKE_BINARY_DIR}/generated/face-detector/FaceDetector.cpp"
    "${CMAKE_BINARY_DIR}/generated/triangle-selector/TriangleSelector.cpp" "${CMAKE_BINARY_DIR}/generated/color-regions/MultiMaterialSegmentation.cpp"
    "${CMAKE_BINARY_DIR}/generated/first-layer/PrintObjectSlice.cpp" "${CMAKE_BINARY_DIR}/generated/support-arches/FillBase.cpp"
    src/desktop_only.cpp src/nanosvg.cpp "${ELEGOO_DIR}/src/slic3r/Utils/ColorSpaceConvert.cpp")
target_compile_definitions(slic3r PUBLIC USE_TBB TBB_USE_CAPTURED_EXCEPTION=0)
target_include_directories(slic3r PUBLIC ${_engine_includes} "${DEPS_INCLUDE_DIR}")
target_link_libraries(slic3r PUBLIC Eigen3::Eigen admesh libigl libnest2d miniz slic3r_cgal
    boost_libs clipper Clipper2 glu-libtess mcut qhull qoi semver expat agg ankerl earcut fast_float nanosvg nlohmann_json
    TBB::tbb NLopt::nlopt "${NOISE_LIB}" "${PNG_LIB}" "${JPEG_LIB}" "${DRACO_LIB}" "${ZLIB_LIB}" Threads::Threads ${CMAKE_DL_LIBS})
if (ENGINE_STEP)
    target_link_libraries(slic3r PUBLIC slic3r_step)
    target_link_libraries(slic3r_step PUBLIC slic3r) # they call each other
endif ()
# libnest2d calls back into libslic3r.
target_precompile_headers(slic3r PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:${S}/pchheader.hpp>")

# ---- The engine: C API, presets, model, slicing and 3D view ----------------------------------------
set(SLIC3R_OPENGL_ES ON)
patched_copy("${ELEGOO_DIR}/src/libvgcode" "${CMAKE_BINARY_DIR}/generated/libvgcode" patches/libvgcode-es.patch)
add_subdirectory("${CMAKE_BINARY_DIR}/generated/libvgcode" "${CMAKE_BINARY_DIR}/libvgcode" EXCLUDE_FROM_ALL)
target_compile_definitions(libvgcode PRIVATE GLAD_GLES2_USE_SYSTEM_EGL=1)
if (IOS)
    target_include_directories(libvgcode PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/shims/ios")
endif ()

# Two files of the desktop interface are reused unchanged. Headers they include but that belong to wxWidgets or
# to the desktop windows are replaced by thin ones.
set(_gui "${CMAKE_BINARY_DIR}/generated/gui")
set(_fake "${CMAKE_BINARY_DIR}/generated/fake")
configure_file("${ELEGOO_DIR}/src/slic3r/GUI/ConfigManipulation.cpp" "${_gui}/ConfigManipulation.cpp" COPYONLY)
configure_file("${ELEGOO_DIR}/src/slic3r/GUI/ConfigManipulation.hpp" "${_gui}/ConfigManipulation.hpp" COPYONLY)
foreach (h I18N.hpp GUI_App.hpp format.hpp MsgDialog.hpp Plater.hpp Field.hpp wx/msgdlg.h)
    file(GENERATE OUTPUT "${_gui}/${h}" CONTENT "#include \"gui/gui_shim.hpp\"\n")
endforeach ()
file(GENERATE OUTPUT "${_fake}/slic3r/GUI/GUI_Preview.hpp" CONTENT "#pragma once\n")

# What opens the window of the 3D view: see src/view/surface.hpp.
if (IOS)
    set(_surface src/view/surface_ios.mm)
    set(_machine src/system_apple.cpp)
    set(_system "-framework OpenGLES" "-framework CoreVideo" "-framework Foundation" "-framework ModelIO")
    set_source_files_properties(${_surface} PROPERTIES COMPILE_OPTIONS -fobjc-arc SKIP_PRECOMPILE_HEADERS ON)
else ()
    set(_surface src/view/surface_egl.cpp)
    set(_machine src/system_linux.cpp)
    if (ANDROID)
        set(_system EGL)
    else ()
        find_library(_system EGL REQUIRED)
    endif ()
endif ()

add_library(slicer_engine SHARED
    src/advisor.cpp src/assembly.cpp src/calibration.cpp src/cut.cpp src/ears.cpp src/emboss.cpp src/engine.cpp src/filaments.cpp src/flush.cpp src/gcode_file.cpp src/i18n.cpp src/measure.cpp src/model.cpp src/paint.cpp src/parts.cpp src/picture.cpp src/plates.cpp src/presets.cpp src/profiles.cpp src/preview.cpp src/ranges.cpp src/slicing.cpp src/tower.cpp src/transform.cpp src/workers.cpp
    src/gui/gui_shim.cpp src/view/renderer.cpp src/view/handles.cpp src/view/hold.cpp src/view/view.cpp ${_surface} ${_machine}
    "${_gui}/ConfigManipulation.cpp" "${ELEGOO_DIR}/src/slic3r/GUI/LibVGCode/LibVGCodeWrapper.cpp")
target_compile_definitions(slicer_engine PRIVATE ENABLE_OPENGL_ES)
target_include_directories(slicer_engine BEFORE PRIVATE "${_fake}" src "${_gui}")
target_link_libraries(slicer_engine PRIVATE slic3r libvgcode ${_system})
target_precompile_headers(slicer_engine PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:${CMAKE_CURRENT_SOURCE_DIR}/src/upstream.hpp>")
set_source_files_properties(src/gui/gui_shim.cpp src/i18n.cpp src/workers.cpp ${_machine} src/android.cpp "${_gui}/ConfigManipulation.cpp"
    "${ELEGOO_DIR}/src/slic3r/GUI/LibVGCode/LibVGCodeWrapper.cpp" PROPERTIES SKIP_PRECOMPILE_HEADERS ON)
if (ANDROID)
    target_sources(slicer_engine PRIVATE src/android.cpp)
    target_link_libraries(slicer_engine PRIVATE android log)
endif ()
# Only the C API is visible, and what nothing uses is dropped.
if (APPLE)
    target_link_options(slicer_engine PRIVATE -Wl,-dead_strip "-Wl,-exported_symbol,_sc_*")
    set_target_properties(slicer_engine PROPERTIES FRAMEWORK TRUE MACOSX_FRAMEWORK_IDENTIFIER com.wicramachine.slicer.engine)
else ()
    target_link_options(slicer_engine PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,--no-undefined)
endif ()
