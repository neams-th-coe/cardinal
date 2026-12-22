cmake_minimum_required(VERSION 3.21)
project(CardinalSuperbuild NONE)

# Superbuild: builds NekRS/OpenMC's own CMake sub-builds, then hands off to
# Cardinal's unmodified Makefile to build the app itself.

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_BINARY_DIR)
  message(FATAL_ERROR
    "Cardinal's CMake build must be configured out-of-source, e.g.\n"
    "  cmake -S ${CMAKE_SOURCE_DIR} -B <build-dir>")
endif()

include(ExternalProject)
list(APPEND CMAKE_MODULE_PATH ${CMAKE_SOURCE_DIR}/cmake)
include(CardinalDependency)
include(CardinalMoosePrereq)
include(CardinalNek5000Tools)

# Defines cardinal-check-container, which every other target depends on first.
include(CardinalContainerChecks)

if(NOT CMAKE_GENERATOR MATCHES "Makefiles")
  message(FATAL_ERROR
    "Cardinal's CMake superbuild requires a Makefiles generator (got "
    "'${CMAKE_GENERATOR}'), so its final build step can share the "
    "invoking make's -j setting via the $(MAKE) convention.")
endif()

# -----------------------------------------------------------------------------
# Options mirroring the Makefile's ENABLE_* switches
# -----------------------------------------------------------------------------
option(ENABLE_NEK         "Build Cardinal with NekRS coupling"    ON)
option(ENABLE_OPENMC      "Build Cardinal with OpenMC coupling"   ON)
option(ENABLE_DAGMC       "Build OpenMC with DAGMC support"       OFF)
option(ENABLE_DOUBLE_DOWN "Use Double-Down for DAGMC ray tracing" OFF)
option(ENABLE_XDG         "Use XDG for OpenMC unstructured mesh tallies" OFF)

# NekRS's own OCCA device backends, off by default to match the container
# build. CUDA/HIP/DPCPP also select PETSc's own GPU backend when built from
# source.
option(ENABLE_CUDA   "Build NekRS/OCCA and PETSc (if from source) with CUDA support" OFF)
option(ENABLE_HIP    "Build NekRS/OCCA and PETSc (if from source) with HIP support" OFF)
option(ENABLE_OPENCL "Build NekRS/OCCA with OpenCL support" OFF)
option(ENABLE_DPCPP  "Build NekRS/OCCA and PETSc (if from source) with SYCL/DPCPP support" OFF)
option(ENABLE_METAL  "Build NekRS/OCCA with Metal support" OFF)

# AMGX needs an Nvidia GPU; force CUDA on too rather than configure an AMGX
# that can never be used.
option(ENABLE_AMGX "Build NekRS with AMGX support" OFF)
if(ENABLE_AMGX AND NOT ENABLE_CUDA)
  message(STATUS "Cardinal: turning on CUDA backend because AMGX was requested")
  set(ENABLE_CUDA ON CACHE BOOL "Build NekRS/OCCA and PETSc (if from source) with CUDA support" FORCE)
endif()

# Exposes NekRS's bundled HYPRE GPU-build switch separately, since it can
# fail independent of everything else here.
option(ENABLE_HYPRE_GPU "Build NekRS's bundled HYPRE with GPU (CUDA/HIP) device support" ON)

# Defaults to ENABLE_NEK's value: useless without NekRS/Nek5000 meshes to
# work with.
option(ENABLE_NEK5000_TOOLS "Build Nek5000's own mesh tools (genbox, genmap, ...)" ${ENABLE_NEK})

set(NEK5000_TOOLS_LIST "exo2nek gmsh2nek" CACHE STRING "Which Nek5000 tools to build: \"core\", \"all\", or a space-separated list of tool names (see tools/maketools)")

set(NEK5000_TOOLS_MAXNEL "150000" CACHE STRING "Max number of elements Nek5000's tools are compiled to handle (maketools' own MAXNEL)")

# Defaults OFF (host-only, faster) instead of configure_petsc.sh's own
# always-on DYNAMIC_ARCH=1, since build and run hosts are usually the same.
option(OPENBLAS_DYNAMIC_ARCH
  "Build PETSc's OpenBLAS for many x86 microarchitectures (portable across mixed-CPU clusters, slower); OFF builds only for the host's own CPU" OFF)

if(ENABLE_DOUBLE_DOWN AND NOT ENABLE_DAGMC)
  message(FATAL_ERROR "ENABLE_DOUBLE_DOWN requires ENABLE_DAGMC")
endif()

# Fails loudly instead of silently downgrading ENABLE_DAGMC like
# check_deps.mk does.
if(ENABLE_DAGMC AND NOT ENABLE_OPENMC)
  message(FATAL_ERROR "ENABLE_DAGMC requires ENABLE_OPENMC")
endif()

if(ENABLE_DAGMC AND NOT ENABLE_DOUBLE_DOWN)
  message(WARNING
    "Cardinal: building with DAGMC but without Double-Down. For mesh-based "
    "geometries, Double-Down can yield speedups of ~100x and is highly "
    "recommended (-DENABLE_DOUBLE_DOWN=ON).")
endif()

if(ENABLE_XDG AND NOT ENABLE_OPENMC)
  message(FATAL_ERROR "ENABLE_XDG requires ENABLE_OPENMC")
endif()

if(ENABLE_OPENMC AND NOT ENABLE_XDG)
  message(WARNING
    "Cardinal: building with OpenMC but without XDG. For unstructured mesh "
    "tallies, XDG can yield speedups of ~3x and is highly recommended "
    "(-DENABLE_XDG=ON).")
endif()

# CMAKE_BUILD_TYPE, left unset, lets METHOD (opt/dbg/..., framework/build.mk)
# control the build instead, mirroring the Makefile. Set explicitly, it's
# sticky, and a conflicting METHOD becomes a configure-time error instead of
# one silently overriding the other.
set(CMAKE_BUILD_TYPE "" CACHE STRING "Build type forwarded to dependency CMake sub-builds (Release or Debug). Leave unset to let the METHOD environment variable control it instead, exactly as in the native Makefile build.")
set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS Release Debug)

if(CMAKE_BUILD_TYPE)
  if(NOT CMAKE_BUILD_TYPE STREQUAL "Release" AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
    message(FATAL_ERROR
      "Cardinal: CMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE} has no corresponding "
      "MOOSE METHOD -- use -DCMAKE_BUILD_TYPE=Release or Debug (or leave it "
      "unset and control the build type with the METHOD environment "
      "variable instead, as in the native Makefile build).")
  endif()

  if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    set(_cardinal_method dbg)
  else()
    set(_cardinal_method opt)  # every METHOD but dbg is Release-family
  endif()

  if(DEFINED ENV{METHOD} AND NOT "$ENV{METHOD}" STREQUAL "")
    if((CMAKE_BUILD_TYPE STREQUAL "Debug" AND NOT "$ENV{METHOD}" STREQUAL "dbg") OR
       (NOT CMAKE_BUILD_TYPE STREQUAL "Debug" AND "$ENV{METHOD}" STREQUAL "dbg"))
      message(FATAL_ERROR
        "Cardinal: METHOD=$ENV{METHOD} in the environment conflicts with the "
        "cached -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}. Cardinal's own "
        "Makefile treats METHOD=dbg as matching CMAKE_BUILD_TYPE=Debug, and "
        "every other METHOD (opt, devel, prof, oprof) as matching "
        "CMAKE_BUILD_TYPE=Release -- those are the only valid pairs. Either "
        "match them (unset METHOD, or export a METHOD that corresponds to "
        "${CMAKE_BUILD_TYPE}), or run 'cmake -UCMAKE_BUILD_TYPE <build-dir>' "
        "to uncache CMAKE_BUILD_TYPE and let METHOD control it again.")
    endif()
    # Overrides the opt/dbg default above with the actual METHOD (devel/
    # prof/oprof, etc.), still consistent with a cached Release.
    set(_cardinal_method "$ENV{METHOD}")
  endif()
else()
  if(DEFINED ENV{METHOD} AND NOT "$ENV{METHOD}" STREQUAL "")
    set(_cardinal_method "$ENV{METHOD}")
  else()
    set(_cardinal_method opt)
  endif()

  # Plain set, not CACHE FORCE: force-writing would flip future reconfigures
  # into the sticky cached branch above even after METHOD changes or is unset.
  if(_cardinal_method STREQUAL "dbg")
    set(CMAKE_BUILD_TYPE Debug)
  else()
    set(CMAKE_BUILD_TYPE Release)
  endif()
endif()

# -----------------------------------------------------------------------------
# Layout: everything (mirrored source, contrib/<dep>, build/<dep>, install/)
# lives directly in the build tree, matching an in-tree Makefile build.
# Cardinal's own Makefile is mirrored as Makefile.cardinal to avoid colliding
# with CMake's own generated Makefile of the same name.
# -----------------------------------------------------------------------------
set(CARDINAL_STAGE_DIR   ${CMAKE_BINARY_DIR})

# Dependencies install to a fixed internal staging path, not
# CMAKE_INSTALL_PREFIX: relocating the real install prefix later must not
# force a reconfigure/rebuild of every dependency.
set(CARDINAL_INSTALL_DIR ${CARDINAL_STAGE_DIR}/install)

# Mirrors Cardinal source into the build tree on every build, so local edits
# and `git pull` are picked up without a reconfigure.
add_custom_target(mirror_source ALL
  COMMAND ${CMAKE_COMMAND}
          -DSOURCE_DIR=${CMAKE_SOURCE_DIR}
          -DDEST_DIR=${CARDINAL_STAGE_DIR}
          -DENABLE_NEK=${ENABLE_NEK}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalMirrorSource.cmake
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
          ${CMAKE_SOURCE_DIR}/Makefile ${CARDINAL_STAGE_DIR}/Makefile.cardinal
  COMMAND ${CMAKE_COMMAND} -E make_directory
          ${CARDINAL_STAGE_DIR}/unit
  # Real source, mirrored on every build like everything else above.
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
          ${CMAKE_SOURCE_DIR}/unit/Makefile ${CARDINAL_STAGE_DIR}/unit/Makefile.unit
  DEPENDS cardinal-check-container
  COMMENT "Mirroring Cardinal source into the build tree"
  VERBATIM)

# This superbuild's own static forwarder, written once at configure time
# rather than mirrored on every build.
configure_file(${CMAKE_SOURCE_DIR}/cmake/UnitMakefile
                ${CARDINAL_STAGE_DIR}/unit/Makefile
                COPYONLY)

# -----------------------------------------------------------------------------
# MOOSE (framework + modules): always required. Not a CMake project, so its
# source is fetched with NO_BUILD -- Cardinal's own Makefile compiles it.
# -----------------------------------------------------------------------------
cardinal_add_submodule_dependency(moose-add
  SUBMODULE_PATH contrib/moose
  SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/moose
  BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/moose
  INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
  MARKER_FILE     .git
  DEPENDS         cardinal-check-container
  NO_BUILD
  NO_GIT_SUBMODULES)

# Checks contrib/moose's versioner.yaml against the running container, so a
# mismatch fails clearly here instead of as a confusing error deep in some
# dependency's own configure or build.
add_custom_target(moose-check-container
  COMMAND ${CMAKE_COMMAND} -DMOOSE_DIR=${CARDINAL_STAGE_DIR}/contrib/moose
          -DCONTAINER_VERSION_CHECK_FATAL=${CONTAINER_VERSION_CHECK_FATAL}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalCheckMooseVersion.cmake
  DEPENDS moose-add
  COMMENT "Cardinal: checking container against contrib/moose's versioner.yaml"
  VERBATIM)

add_custom_target(moose DEPENDS moose-add moose-check-container)

# -----------------------------------------------------------------------------
# WASP/libMesh/PETSc: each is either pre-built or built from source via
# MOOSE's own scripts. A pre-built LIBMESH_DIR requires PETSC_DIR too (no way
# to discover which PETSc it was built against otherwise); WASP has no
# dependency on either and can be given independently.
# -----------------------------------------------------------------------------
set(WASP_DIR    "$ENV{WASP_DIR}"    CACHE PATH "Top-level WASP install (leave unset to build from source)")
set(LIBMESH_DIR "$ENV{LIBMESH_DIR}" CACHE PATH "Top-level libMesh install (leave unset to build from source; requires PETSC_DIR also set)")
set(PETSC_DIR   "$ENV{PETSC_DIR}"   CACHE PATH "Top-level PETSc install (leave unset to build from source)")
set(HDF5_ROOT   "$ENV{HDF5_ROOT}"   CACHE PATH "Top-level HDF5 install (default: derived from PETSC_DIR)")

if(LIBMESH_DIR AND NOT PETSC_DIR)
  message(FATAL_ERROR
    "Cardinal: LIBMESH_DIR is set but PETSC_DIR is not -- a pre-built "
    "libMesh was compiled against some specific PETSc, and there's no way "
    "to discover which one from LIBMESH_DIR alone. Set PETSC_DIR too.")
endif()

if(NOT PETSC_DIR)
  set(CARDINAL_BUILD_PETSC TRUE)
else()
  set(CARDINAL_BUILD_PETSC FALSE)
endif()
if(NOT LIBMESH_DIR)
  set(CARDINAL_BUILD_LIBMESH TRUE)
else()
  set(CARDINAL_BUILD_LIBMESH FALSE)
endif()
if(NOT WASP_DIR)
  set(CARDINAL_BUILD_WASP TRUE)
else()
  set(CARDINAL_BUILD_WASP FALSE)
endif()

# Asks libMesh directly for its compilers if pre-built (most authoritative);
# otherwise asks CMake's FindMPI, since libMesh doesn't exist yet to ask.
if(NOT CARDINAL_BUILD_LIBMESH)
  if(NOT EXISTS ${LIBMESH_DIR}/bin/libmesh-config)
    message(FATAL_ERROR "Could not find ${LIBMESH_DIR}/bin/libmesh-config -- is LIBMESH_DIR (${LIBMESH_DIR}) correct?")
  endif()

  # Needed before `make` starts (framework/build.mk derives this too late
  # for our configure steps).
  execute_process(COMMAND ${LIBMESH_DIR}/bin/libmesh-config --cc
    OUTPUT_VARIABLE LIBMESH_CC OUTPUT_STRIP_TRAILING_WHITESPACE)
  execute_process(COMMAND ${LIBMESH_DIR}/bin/libmesh-config --cxx
    OUTPUT_VARIABLE LIBMESH_CXX OUTPUT_STRIP_TRAILING_WHITESPACE)
  execute_process(COMMAND ${LIBMESH_DIR}/bin/libmesh-config --fc
    OUTPUT_VARIABLE LIBMESH_FC OUTPUT_STRIP_TRAILING_WHITESPACE)

  foreach(_c LIBMESH_CC LIBMESH_CXX LIBMESH_FC)
    if(NOT ${_c})
      message(FATAL_ERROR "libmesh-config did not report a compiler for ${_c}")
    endif()
  endforeach()

  message(STATUS "Cardinal: compilers from libmesh-config -- CC=${LIBMESH_CC} CXX=${LIBMESH_CXX} FC=${LIBMESH_FC}")
else()
  # Doesn't trust CC/CXX/FC from the environment -- those can be MPI-unaware
  # by accident (e.g. an HPC compiler module), and PETSc's/libMesh's configure
  # require an MPI compiler, failing confusingly deep in the build otherwise.
  # FindMPI resolves the real MPI wrappers (including Cray's already-MPI-
  # capable cc/CC/ftn) instead of taking CC/CXX/FC at face value.
  enable_language(C CXX Fortran)
  find_package(MPI REQUIRED COMPONENTS C CXX Fortran)
  set(LIBMESH_CC  ${MPI_C_COMPILER})
  set(LIBMESH_CXX ${MPI_CXX_COMPILER})
  set(LIBMESH_FC  ${MPI_Fortran_COMPILER})

  message(STATUS "Cardinal: building libMesh with CC=${LIBMESH_CC} CXX=${LIBMESH_CXX} FC=${LIBMESH_FC}")
endif()

# Converts a compiler wrapper with embedded spaces (e.g. "ccache mpicc") into
# a semicolon-separated CMake list, so CMake treats the extra words as
# required compiler arguments rather than one invalid path. Only used for
# CMAKE_ARGS below -- OCCA_CXX and the plain CC/CXX/FC exports further down
# take these raw.
# $<SEMICOLON>, not a literal ';': a literal would split this into separate
# CMAKE_ARGS entries instead of one list value.
string(REPLACE " " "$<SEMICOLON>" LIBMESH_CC_LIST  "${LIBMESH_CC}")
string(REPLACE " " "$<SEMICOLON>" LIBMESH_CXX_LIST "${LIBMESH_CXX}")
string(REPLACE " " "$<SEMICOLON>" LIBMESH_FC_LIST  "${LIBMESH_FC}")

if(CARDINAL_BUILD_PETSC OR CARDINAL_BUILD_LIBMESH OR CARDINAL_BUILD_WASP)
  set(_moose_dir     ${CARDINAL_STAGE_DIR}/contrib/moose)
  set(_moose_scripts ${_moose_dir}/scripts)

  # MOOSE's build scripts call `make -jN` with an explicit number internally
  # (not $(MAKE)), so they can't join cmake --build's own jobserver -- some
  # concrete N is unavoidable. Defaults from CMAKE_BUILD_PARALLEL_LEVEL if set
  # at configure time, else min(available cores, 16).
  set(MOOSE_BUILD_PARALLELISM "$ENV{CMAKE_BUILD_PARALLEL_LEVEL}" CACHE STRING "Parallel jobs (-j) for building PETSc/libMesh/WASP from source. Defaults from CMAKE_BUILD_PARALLEL_LEVEL if set in the environment, else min(available cores, 16).")
  if(NOT MOOSE_BUILD_PARALLELISM)
    cmake_host_system_information(RESULT _ncpu QUERY NUMBER_OF_LOGICAL_CORES)
    if(_ncpu GREATER 16)
      set(_default_moose_build_parallelism 16)
    else()
      set(_default_moose_build_parallelism ${_ncpu})
    endif()
    # Capped at 16 so an unattended default doesn't grab a whole shared/
    # login-node machine.
    set(MOOSE_BUILD_PARALLELISM ${_default_moose_build_parallelism} CACHE STRING "Parallel jobs (-j) for building PETSc/libMesh/WASP from source. Defaults from CMAKE_BUILD_PARALLEL_LEVEL if set in the environment, else min(available cores, 16)." FORCE)
    message(WARNING
      "Cardinal: MOOSE_BUILD_PARALLELISM not set (nor CMAKE_BUILD_PARALLEL_LEVEL "
      "in the environment) -- defaulting to ${MOOSE_BUILD_PARALLELISM} "
      "(min(available cores, 16)); these scripts can't share cmake --build's "
      "own -j. Set -DMOOSE_BUILD_PARALLELISM=<N> (or edit it in ccmake) to "
      "override.")
  endif()

  # Extra arguments forwarded verbatim to each script's own configure, after
  # our hard-coded args -- since PETSc's/libMesh's configure treat repeated
  # --key=value as last-one-wins, these can override our own args too, not
  # just add to them.
  set(PETSC_SCRIPT_ARGS   "" CACHE STRING "Extra arguments appended to update_and_rebuild_petsc.sh's full (non-\"--fast\") configure run.")
  set(LIBMESH_SCRIPT_ARGS "" CACHE STRING "Extra arguments appended to update_and_rebuild_libmesh.sh's full (non-\"--fast\") configure run.")
  set(WASP_SCRIPT_ARGS    "" CACHE STRING "Extra arguments appended to update_and_rebuild_wasp.sh's full (non-\"--fast\") configure run.")
  separate_arguments(PETSC_SCRIPT_ARGS)
  separate_arguments(LIBMESH_SCRIPT_ARGS)
  separate_arguments(WASP_SCRIPT_ARGS)

  # These scripts run as a plain custom command, so inherited MAKEFLAGS (stale
  # jobserver fds from e.g. "-j16 --jobserver-auth=...") no longer point at a
  # real jobserver -- PETSc's own rules then assume one exists and add no
  # parallelism of their own, building one file at a time. Overriding
  # MAKEFLAGS to a clean -jN makes Make bootstrap a fresh, working jobserver
  # instead.
  set(_moose_makeflags MAKEFLAGS=-j${MOOSE_BUILD_PARALLELISM})

  if(CARDINAL_BUILD_PETSC)
    set(PETSC_ARCH "arch-moose" CACHE STRING "PETSc build arch (matches update_and_rebuild_petsc.sh/Makefile's own default)")
    # PETSc installs in place at $PETSC_DIR/$PETSC_ARCH. Plain set, not
    # CACHE FORCE.
    set(PETSC_DIR ${_moose_dir}/petsc)

    # Overrides configure_petsc.sh's own hardcoded DYNAMIC_ARCH=1 (last-one-
    # wins, appended after it) without touching that script.
    if(OPENBLAS_DYNAMIC_ARCH)
      set(_petsc_openblas_dynamic_arch 1)
    else()
      set(_petsc_openblas_dynamic_arch 0)
    endif()

    # PETSc's configure auto-detects any CUDA/HIP toolkit on the host and
    # silently builds GPU-enabled Kokkos unless told otherwise; tie this to
    # the same ENABLE_CUDA/ENABLE_HIP toggles as NekRS/OCCA instead.
    if(ENABLE_CUDA)
      set(_petsc_with_cuda 1)
    else()
      set(_petsc_with_cuda 0)
    endif()
    if(ENABLE_HIP)
      set(_petsc_with_hip 1)
    else()
      set(_petsc_with_hip 0)
    endif()
    if(ENABLE_DPCPP)
      set(_petsc_with_sycl 1)
    else()
      set(_petsc_with_sycl 0)
    endif()

    cardinal_add_moose_prereq(petsc
      SCRIPT      ${_moose_scripts}/update_and_rebuild_petsc.sh
      SOURCE_DIR  ${_moose_dir}/petsc
      ENV         CC=${LIBMESH_CC} CXX=${LIBMESH_CXX} FC=${LIBMESH_FC}
                  PETSC_ARCH=${PETSC_ARCH}
                  MOOSE_JOBS=${MOOSE_BUILD_PARALLELISM}
                  ${_moose_makeflags}
      SCRIPT_ARGS --download-openblas-make-options=DYNAMIC_ARCH=${_petsc_openblas_dynamic_arch}
                  --with-cuda=${_petsc_with_cuda}
                  --with-hip=${_petsc_with_hip}
                  --with-sycl=${_petsc_with_sycl}
                  ${PETSC_SCRIPT_ARGS}
      DEPENDS     moose cardinal-check-container)
  endif()

  if(CARDINAL_BUILD_LIBMESH)
    set(_libmesh_depends moose cardinal-check-container)
    if(CARDINAL_BUILD_PETSC)
      list(APPEND _libmesh_depends petsc)
    endif()

    # Disables XDR (legacy binary I/O; Cardinal normally uses Exodus) since
    # HPC login nodes commonly lack libtirpc-devel, which libMesh's configure
    # otherwise hard-requires by default.
    cardinal_add_moose_prereq(libmesh
      SCRIPT      ${_moose_scripts}/update_and_rebuild_libmesh.sh
      SOURCE_DIR  ${_moose_dir}/libmesh
      ENV         CC=${LIBMESH_CC} CXX=${LIBMESH_CXX} FC=${LIBMESH_FC}
                  PETSC_DIR=${PETSC_DIR} PETSC_ARCH=${PETSC_ARCH}
                  METHOD=${_cardinal_method}
                  MOOSE_JOBS=${MOOSE_BUILD_PARALLELISM}
                  ${_moose_makeflags}
      SCRIPT_ARGS --disable-xdr-required --disable-xdr
                  ${LIBMESH_SCRIPT_ARGS}
      DEPENDS     ${_libmesh_depends})

    # Plain set, not CACHE FORCE.
    set(LIBMESH_DIR ${_moose_dir}/libmesh/installed)
  endif()

  if(CARDINAL_BUILD_WASP)
    cardinal_add_moose_prereq(wasp
      SCRIPT     ${_moose_scripts}/update_and_rebuild_wasp.sh
      SOURCE_DIR ${_moose_dir}/framework/contrib/wasp
      ENV        CC=${LIBMESH_CC} CXX=${LIBMESH_CXX} FC=${LIBMESH_FC}
                 MOOSE_JOBS=${MOOSE_BUILD_PARALLELISM}
                 ${_moose_makeflags}
      SCRIPT_ARGS ${WASP_SCRIPT_ARGS}
      DEPENDS    moose cardinal-check-container)

    # Plain set, not CACHE FORCE.
    set(WASP_DIR ${_moose_dir}/framework/contrib/wasp/install)
  endif()

  # Serializes petsc's and wasp's configure steps only (not their builds):
  # both run `git submodule update` against the same shared MOOSE_DIR
  # checkout and race on .git/config without this.
  if(CARDINAL_BUILD_PETSC AND CARDINAL_BUILD_WASP)
    add_dependencies(wasp-configure petsc-configure)
  endif()

  # PETSC_DIR/LIBMESH_DIR/WASP_DIR stay plain, non-cache overrides:
  # force-writing one would make a from-source build look pre-built on the
  # next reconfigure, and fail since nothing is actually installed at that
  # path yet.
endif()

# Derived from PETSC_DIR, but the layout differs between a from-source build
# ($PETSC_DIR/$PETSC_ARCH) and an externally-provided flat prefix. Forced
# into the cache (safe here; nothing else branches on whether it was
# user-set) so it reaches Cardinal's own Makefile step too, not just MOAB's/
# OpenMC's CMAKE_ARGS.
#
# Runs regardless of whether PETSc/libMesh/WASP were pre-built, not just
# when built from source.
if(NOT HDF5_ROOT)
  if(CARDINAL_BUILD_PETSC)
    set(HDF5_ROOT ${PETSC_DIR}/${PETSC_ARCH} CACHE PATH "Top-level HDF5 install (default: derived from PETSC_DIR)" FORCE)
  else()
    set(HDF5_ROOT ${PETSC_DIR} CACHE PATH "Top-level HDF5 install (default: derived from PETSC_DIR)" FORCE)
  endif()
endif()

# -----------------------------------------------------------------------------
# nuclear_data: required whenever ENABLE_OPENMC is on. Not a CMake project,
# just a header to include.
# -----------------------------------------------------------------------------
if(ENABLE_OPENMC)
  cardinal_add_submodule_dependency(nuclear_data
    SUBMODULE_PATH contrib/nuclear_data
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/nuclear_data
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/nuclear_data
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    MARKER_FILE     .git
    DEPENDS         cardinal-check-container
    NO_BUILD
    NO_GIT_SUBMODULES)
endif()

# -----------------------------------------------------------------------------
# NekRS
# -----------------------------------------------------------------------------

# Mirrors config/nekrs.mk's own NEKRS_CFLAGS/CXXFLAGS/FFLAGS/NEK5000_PPLIST
# and OCCA_CXXFLAGS -- user-tunable, not fixed.
set(NEKRS_CFLAGS   "" CACHE STRING "Extra CMAKE_C_FLAGS for NekRS's own CMake build")
set(NEKRS_CXXFLAGS "" CACHE STRING "Extra CMAKE_CXX_FLAGS for NekRS's own CMake build")
set(NEKRS_FFLAGS   "" CACHE STRING "Extra CMAKE_Fortran_FLAGS for NekRS's own CMake build")
set(NEKRS_NEK5000_PPLIST "PARRSB DPROCMAP" CACHE STRING "NekRS's own NEK5000_PPLIST")
set(OCCA_CXXFLAGS "-O2 -ftree-vectorize -funroll-loops -march=native -mtune=native"
  CACHE STRING "Compiler flags OCCA uses to JIT-compile its own CPU kernels at runtime (a NekRS build-time setting only in the sense that it's baked into the installed nekrs.conf; OCCA itself reads it fresh from the environment at every kernel compile)")

if(ENABLE_NEK)
  # NekRS's own CMakeLists defaults OCCA_ENABLE_CUDA/HIP/DPCPP to ON
  # regardless of caller, silently building GPU backends (and HYPRE) on any
  # host where those toolkits happen to be present. Forward our own
  # ENABLE_CUDA/HIP/OPENCL/DPCPP/METAL as OCCA's own cache variables instead,
  # so a later `set(... CACHE ...)` can't turn them back on.
  cardinal_add_submodule_dependency(nekrs
    SUBMODULE_PATH contrib/nekRS
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/nekRS
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/nekrs
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         cardinal-check-container
    CMAKE_ARGS
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      # Explicit, not left unset: avoids falling back to ambient CFLAGS/
      # CXXFLAGS/FFLAGS.
      "-DCMAKE_C_FLAGS=${NEKRS_CFLAGS}"
      "-DCMAKE_CXX_FLAGS=${NEKRS_CXXFLAGS}"
      "-DCMAKE_Fortran_FLAGS=${NEKRS_FFLAGS}"
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      -DCMAKE_INSTALL_MESSAGE=LAZY
      "-DNEK5000_PPLIST=${NEKRS_NEK5000_PPLIST}"
      -DOCCA_CXX=${LIBMESH_CC}
      "-DOCCA_CXXFLAGS=${OCCA_CXXFLAGS}"
      -DENABLE_AMGX=${ENABLE_AMGX}
      -DENABLE_HYPRE_GPU=${ENABLE_HYPRE_GPU}
      -DOCCA_ENABLE_CUDA=${ENABLE_CUDA}
      -DOCCA_ENABLE_HIP=${ENABLE_HIP}
      -DOCCA_ENABLE_OPENCL=${ENABLE_OPENCL}
      -DOCCA_ENABLE_DPCPP=${ENABLE_DPCPP}
      -DOCCA_ENABLE_METAL=${ENABLE_METAL})

  # NekRS's own CI test fixtures -- not needed to build, only to run its
  # tests.
  cardinal_add_submodule_dependency(nek_ci
    SUBMODULE_PATH test/tests/nek_ci
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/test/tests/nek_ci
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/nek_ci
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    MARKER_FILE     .git
    DEPENDS         cardinal-check-container
    NO_BUILD
    NO_GIT_SUBMODULES)
endif()

# -----------------------------------------------------------------------------
# Nek5000's own tools (genbox, genmap, ...): a convenience build for users,
# not one of Cardinal's dependencies. Not a git submodule (no commit to pin,
# no CMake build of its own).
# -----------------------------------------------------------------------------
if(ENABLE_NEK5000_TOOLS)
  cardinal_add_nek5000_tools(nek5000-tools
    LOCAL_PATH  contrib/Nek5000
    SOURCE_DIR  ${CARDINAL_STAGE_DIR}/contrib/Nek5000
    INSTALL_DIR ${CARDINAL_INSTALL_DIR}/bin
    GIT_URL     https://github.com/Nek5000/Nek5000.git
    TOOLS       ${NEK5000_TOOLS_LIST}
    FC          ${LIBMESH_FC}
    CC          ${LIBMESH_CC}
    MAXNEL      ${NEK5000_TOOLS_MAXNEL}
    DEPENDS     cardinal-check-container)
endif()

# -----------------------------------------------------------------------------
# Embree: ray-tracing backend shared by Double-Down (DAGMC) and XDG, built
# whenever either wants it, independent of ENABLE_DAGMC.
# -----------------------------------------------------------------------------
if(ENABLE_DOUBLE_DOWN OR ENABLE_XDG)
  cardinal_add_submodule_dependency(embree
    SUBMODULE_PATH contrib/embree
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/embree
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/embree
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         cardinal-check-container
    CMAKE_ARGS
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      -DCMAKE_INSTALL_LIBDIR=lib
      -DCMAKE_INSTALL_MESSAGE=LAZY
      -DEMBREE_TUTORIALS=OFF
      -DEMBREE_TASKING_SYSTEM=INTERNAL
      -DEMBREE_IGNORE_CMAKE_CXX_FLAGS=OFF
      # Disables Intel-exclusive ISAs, matching the Makefile's own portable
      # default.
      -DEMBREE_MAX_ISA=NONE
      -DEMBREE_ISA_SSE2=OFF
      -DEMBREE_ISA_SSE42=OFF
      -DEMBREE_ISA_AVX=OFF
      -DEMBREE_ISA_AVX2=ON
      -DEMBREE_ISA_AVX512=OFF)
endif()

# -----------------------------------------------------------------------------
# DAGMC/MOAB/double-down: CAD/mesh-based geometry support, consumed by OpenMC
# via -DDAGMC_DIR. DAGMC needs MOAB always, and double-down only when
# ENABLE_DOUBLE_DOWN is on.
# -----------------------------------------------------------------------------
if(ENABLE_DAGMC)
  # Matches the Makefile's own default.
  set(EIGEN3_DIR "$ENV{EIGEN3_DIR}" CACHE PATH "Top-level eigen3 dir (should contain FindEigen3.cmake); default: derived from LIBMESH_DIR")
  if(NOT EIGEN3_DIR)
    set(EIGEN3_DIR ${LIBMESH_DIR}/include CACHE PATH "Top-level eigen3 dir (should contain FindEigen3.cmake); default: derived from LIBMESH_DIR" FORCE)
  endif()

  # MOAB's configure does a hard find_package(HDF5 REQUIRED) against
  # HDF5_ROOT; when PETSc is built from source that path doesn't exist until
  # PETSc finishes, so this needs an explicit DEPENDS on petsc to avoid
  # racing (observed: "Could NOT find HDF5" when moab-configure won the
  # race). No libmesh dependency is needed: moab's own Eigen3 lookup is
  # OPTIONAL_COMPONENTS, so a missing path there is non-fatal.
  set(_moab_depends cardinal-check-container)
  if(CARDINAL_BUILD_PETSC)
    list(APPEND _moab_depends petsc)
  endif()

  cardinal_add_submodule_dependency(moab
    SUBMODULE_PATH contrib/moab
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/moab
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/moab
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         ${_moab_depends}
    CMAKE_ARGS
      -DENABLE_MPI=ON
      -DENABLE_HDF5=ON
      -DENABLE_TESTING=OFF
      -DENABLE_BLASLAPACK=OFF
      -DEIGEN3_DIR=${EIGEN3_DIR}
      -DHDF5_DIR=${HDF5_ROOT}
      # -DHDF5_DIR alone isn't enough: MOAB's find_package(HDF5 REQUIRED)
      # resolves via CMake's bundled FindHDF5.cmake, which only consults
      # HDF5_ROOT (or $ENV{HDF5_ROOT}), not HDF5_DIR.
      -DHDF5_ROOT=${HDF5_ROOT}
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      # $<SEMICOLON>, not a literal ';': a literal would split this into two
      # separate CMAKE_ARGS entries.
      -DCMAKE_INSTALL_RPATH=${HDF5_ROOT}/lib$<SEMICOLON>${CARDINAL_INSTALL_DIR}/lib
      -DCMAKE_INSTALL_LIBDIR=lib
      -DCMAKE_INSTALL_MESSAGE=LAZY)

  # Works around a bug in MOAB's own exported CMake config -- see
  # CardinalFixupMoabConfig.cmake. Patches both the build-tree template and
  # the installed copy, since Cardinal's own Makefile later re-installs MOAB
  # unconditionally and would otherwise overwrite the installed fix with the
  # un-patched template.
  add_custom_target(moab_fixup
    COMMAND ${CMAKE_COMMAND}
            -DMOAB_CONFIG=${CARDINAL_STAGE_DIR}/build/moab/MOABConfig.cmake
            -P ${CMAKE_SOURCE_DIR}/cmake/CardinalFixupMoabConfig.cmake
    COMMAND ${CMAKE_COMMAND}
            -DMOAB_CONFIG=${CARDINAL_INSTALL_DIR}/lib/cmake/MOAB/MOABConfig.cmake
            -P ${CMAKE_SOURCE_DIR}/cmake/CardinalFixupMoabConfig.cmake
    DEPENDS moab-install
    COMMENT "Cardinal: patching MOABConfig.cmake (CMP0004 workaround)"
    VERBATIM)

  if(ENABLE_DOUBLE_DOWN)
    cardinal_add_submodule_dependency(doubledown
      SUBMODULE_PATH contrib/double-down
      SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/double-down
      BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/double-down
      INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
      DEPENDS         moab moab_fixup embree cardinal-check-container
      CMAKE_ARGS
        -DEMBREE_DIR=${CARDINAL_INSTALL_DIR}
        -DMOAB_DIR=${CARDINAL_INSTALL_DIR}
        -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
        -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
        -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
        -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
        -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
        -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
        -DCMAKE_INSTALL_LIBDIR=lib
        -DCMAKE_INSTALL_MESSAGE=LAZY)
  endif()

  set(_dagmc_depends moab moab_fixup cardinal-check-container)
  if(ENABLE_DOUBLE_DOWN)
    list(APPEND _dagmc_depends doubledown embree)
  endif()

  # DOUBLE_DOWN/Eigen3_DIR/MOAB_DIR casing matches dagmc.mk's own -D flags
  # exactly.
  cardinal_add_submodule_dependency(dagmc
    SUBMODULE_PATH contrib/DAGMC
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/DAGMC
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/DAGMC
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         ${_dagmc_depends}
    CMAKE_ARGS
      -DBUILD_TALLY=OFF
      -DBUILD_TESTS=OFF
      -DBUILD_CI_TESTS=OFF
      -DBUILD_STATIC_LIBS=OFF
      -DBUILD_STATIC_EXE=OFF
      -DBUILD_UWUW=OFF
      -DENABLE_NETCDF=ON
      -DDOUBLE_DOWN=${ENABLE_DOUBLE_DOWN}
      -DDOUBLE_DOWN_DIR=${CARDINAL_INSTALL_DIR}
      -DEigen3_DIR=${EIGEN3_DIR}
      -DMOAB_DIR=${CARDINAL_INSTALL_DIR}
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      -DCMAKE_INSTALL_LIBDIR=lib
      -DCMAKE_INSTALL_MESSAGE=LAZY)
endif()

# -----------------------------------------------------------------------------
# XDG: OpenMC's unstructured-mesh-tally backend, consumed via -DXDG_DIR.
# Needs Embree but, unlike DAGMC/double-down, not MOAB.
# -----------------------------------------------------------------------------
if(ENABLE_XDG)
  cardinal_add_submodule_dependency(xdg
    SUBMODULE_PATH contrib/xdg
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/xdg
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/xdg
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         embree cardinal-check-container
    CMAKE_ARGS
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      -DCMAKE_INSTALL_LIBDIR=lib
      -DCMAKE_INSTALL_MESSAGE=LAZY
      -DEMBREE_DIR=${CARDINAL_INSTALL_DIR}
      -DXDG_ENABLE_MOAB=OFF
      -DXDG_ENABLE_LIBMESH=ON
      -DXDG_LINK_MPI=ON
      -DXDG_ENABLE_EMBREE=ON
      -DXDG_BUILD_TESTS=OFF
      -DXDG_BUILD_TOOLS=OFF
      -DXDG_BUILD_EXAMPLES=OFF)

  # OpenMC's and XDG's own vendored fmt libraries can collide in the shared
  # install prefix; same crude cleanup as the Makefile's build_xdg, run right
  # before xdg's own install step.
  add_custom_target(xdg_fmt_fixup
    COMMAND ${CMAKE_COMMAND} -E rm -rf
            ${CARDINAL_INSTALL_DIR}/lib/cmake/fmt
            ${CARDINAL_INSTALL_DIR}/lib/pkgconfig/fmt.pc
            ${CARDINAL_INSTALL_DIR}/lib/libfmt.a
    DEPENDS xdg-build
    COMMENT "Cardinal: removing any existing fmt install before installing xdg"
    VERBATIM)
  add_dependencies(xdg-install xdg_fmt_fixup)
endif()

# -----------------------------------------------------------------------------
# OpenMC
# -----------------------------------------------------------------------------
if(ENABLE_OPENMC)
  # libmesh only needs a DEPENDS when built from source; a pre-built
  # install is already there to find.
  set(_openmc_depends cardinal-check-container)
  if(CARDINAL_BUILD_LIBMESH)
    list(APPEND _openmc_depends libmesh)
  endif()
  if(ENABLE_DAGMC)
    list(APPEND _openmc_depends dagmc)
  endif()
  if(ENABLE_XDG)
    list(APPEND _openmc_depends xdg)
  endif()

  # Points OpenMC's own FetchContent at a local fmt/pugixml checkout instead
  # of fetching from network, when one is already present -- unlike every
  # other dependency here, these are optional: skipped (no clone fallback)
  # if absent, since OpenMC's own FetchContent still works without them.
  set(_openmc_fetchcontent_args "")
  cardinal_submodule_populated(contrib/fmt _fmt_populated)
  if(_fmt_populated)
    add_custom_target(openmc_fmt_mirror
      COMMAND ${CMAKE_COMMAND}
              -DIN_SOURCE_DIR=${CMAKE_SOURCE_DIR}/contrib/fmt
              -DDEST_DIR=${CARDINAL_STAGE_DIR}/contrib/fmt
              -P ${CMAKE_SOURCE_DIR}/cmake/CardinalMirrorSubmodule.cmake
      DEPENDS cardinal-check-container
      COMMENT "Cardinal: mirroring contrib/fmt into the build tree for openmc"
      VERBATIM)
    list(APPEND _openmc_depends openmc_fmt_mirror)
    list(APPEND _openmc_fetchcontent_args -DFETCHCONTENT_SOURCE_DIR_FMT=${CARDINAL_STAGE_DIR}/contrib/fmt)
  endif()
  cardinal_submodule_populated(contrib/pugixml _pugixml_populated)
  if(_pugixml_populated)
    add_custom_target(openmc_pugixml_mirror
      COMMAND ${CMAKE_COMMAND}
              -DIN_SOURCE_DIR=${CMAKE_SOURCE_DIR}/contrib/pugixml
              -DDEST_DIR=${CARDINAL_STAGE_DIR}/contrib/pugixml
              -P ${CMAKE_SOURCE_DIR}/cmake/CardinalMirrorSubmodule.cmake
      DEPENDS cardinal-check-container
      COMMENT "Cardinal: mirroring contrib/pugixml into the build tree for openmc"
      VERBATIM)
    list(APPEND _openmc_depends openmc_pugixml_mirror)
    list(APPEND _openmc_fetchcontent_args -DFETCHCONTENT_SOURCE_DIR_PUGIXML=${CARDINAL_STAGE_DIR}/contrib/pugixml)
  endif()

  cardinal_add_submodule_dependency(openmc
    SUBMODULE_PATH contrib/openmc
    SOURCE_DIR      ${CARDINAL_STAGE_DIR}/contrib/openmc
    BINARY_DIR      ${CARDINAL_STAGE_DIR}/build/openmc
    INSTALL_DIR     ${CARDINAL_INSTALL_DIR}
    DEPENDS         ${_openmc_depends}
    CMAKE_ARGS
      -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}
      -DOPENMC_USE_LIBMESH=ON
      -DOPENMC_USE_MPI=ON
      -DOPENMC_USE_DAGMC=${ENABLE_DAGMC}
      -DOPENMC_USE_XDG=${ENABLE_XDG}
      -DDAGMC_DIR=${CARDINAL_INSTALL_DIR}
      -DXDG_DIR=${CARDINAL_INSTALL_DIR}
      -DOPENMC_FORCE_FETCHCONTENT=ON
      -DOPENMC_BUILD_TESTS=OFF
      ${_openmc_fetchcontent_args}
      -DCMAKE_C_COMPILER=${LIBMESH_CC_LIST}
      -DCMAKE_CXX_COMPILER=${LIBMESH_CXX_LIST}
      -DCMAKE_Fortran_COMPILER=${LIBMESH_FC_LIST}
      -DCMAKE_PREFIX_PATH=${LIBMESH_DIR}
      -DHDF5_ROOT=${HDF5_ROOT}
      -DCMAKE_INSTALL_PREFIX=${CARDINAL_INSTALL_DIR}
      -DCMAKE_INSTALL_LIBDIR=${CARDINAL_INSTALL_DIR}/lib
      -DCMAKE_CXX_STANDARD=17
      "-DCMAKE_CXX_FLAGS=-Wno-error=reorder"
      -DCMAKE_INSTALL_MESSAGE=LAZY)
endif()

# -----------------------------------------------------------------------------
# Final step: hand off to Cardinal's unmodified Makefile.
# -----------------------------------------------------------------------------
set(_cardinal_depends mirror_source moose cardinal-check-container)
if(CARDINAL_BUILD_WASP)
  list(APPEND _cardinal_depends wasp)
endif()
if(CARDINAL_BUILD_LIBMESH)
  list(APPEND _cardinal_depends libmesh)  # pulls in petsc transitively, if we're building that too
endif()
set(_make_enable_args
  ENABLE_NEK=$<IF:$<BOOL:${ENABLE_NEK}>,yes,no>
  ENABLE_OPENMC=$<IF:$<BOOL:${ENABLE_OPENMC}>,yes,no>
  ENABLE_DAGMC=$<IF:$<BOOL:${ENABLE_DAGMC}>,yes,no>
  ENABLE_DOUBLE_DOWN=$<IF:$<BOOL:${ENABLE_DOUBLE_DOWN}>,yes,no>
  ENABLE_XDG=$<IF:$<BOOL:${ENABLE_XDG}>,yes,no>)


if(ENABLE_NEK)
  list(APPEND _cardinal_depends nekrs nek_ci)
endif()
if(ENABLE_OPENMC)
  list(APPEND _cardinal_depends openmc nuclear_data)
endif()
# Redundant with openmc's own DEPENDS (chains to dagmc/xdg transitively),
# listed here too for a reader tracing this list directly.
if(ENABLE_DAGMC)
  list(APPEND _cardinal_depends dagmc)
endif()
if(ENABLE_XDG)
  list(APPEND _cardinal_depends xdg)
endif()

add_custom_target(cardinal ALL
  # Build-time guard (not just configure-time): catches `METHOD=<other>
  # cmake --build` with no reconfigure, which would otherwise silently keep
  # building the originally-configured METHOD.
  COMMAND ${CMAKE_COMMAND} -DCARDINAL_METHOD=${_cardinal_method}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalCheckMethod.cmake
  # Forces computed paths so Cardinal's own Makefile doesn't silently fall
  # back to the ambient environment or its own from-source defaults, and
  # freezes METHOD to what this configuration was actually built for.
  # OPENMC_CROSS_SECTIONS is deliberately left out: it must come from the
  # invoking shell, not get frozen at configure time.
  COMMAND ${CMAKE_COMMAND} -E env
          NEKRS_HOME=${CARDINAL_INSTALL_DIR}
          CONTRIB_INSTALL_DIR=${CARDINAL_INSTALL_DIR}
          HDF5_ROOT=${HDF5_ROOT}
          PETSC_DIR=${PETSC_DIR}
          LIBMESH_DIR=${LIBMESH_DIR}
          WASP_DIR=${WASP_DIR}
          METHOD=${_cardinal_method}
          # Env vars, not `make VAR=value` args: a command-line value would
          # unconditionally override the Makefile's own later `:=`
          # reassignments (e.g. check_deps.mk's ENABLE_DAGMC downgrade),
          # breaking it.
          ${_make_enable_args}
          --
          # $(MAKE), not `make`/`make -jN`: shares cmake --build's own
          # jobserver.
          $(MAKE) -f Makefile.cardinal
  WORKING_DIRECTORY ${CARDINAL_STAGE_DIR}
  DEPENDS ${_cardinal_depends}
  COMMENT "Building Cardinal via its own Makefile in ${CARDINAL_STAGE_DIR}"
  USES_TERMINAL
  VERBATIM)

# unit/Makefile.unit: Cardinal's own unit-test build, copied (not modified)
# by mirror_source above. Not ALL (opt-in, like cardinal-install). It's a
# fully independent native-Makefile build with its own ENABLE_*/PETSC_DIR/
# etc. defaults and no knowledge of how this superbuild was configured, so
# this target forces the same settings as "cardinal" above -- NEKRS_HOME
# excepted, since it computes that itself unconditionally.
add_custom_target(cardinal-unit
  COMMAND ${CMAKE_COMMAND} -DCARDINAL_METHOD=${_cardinal_method}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalCheckMethod.cmake
  COMMAND ${CMAKE_COMMAND} -E env
          CONTRIB_INSTALL_DIR=${CARDINAL_INSTALL_DIR}
          HDF5_ROOT=${HDF5_ROOT}
          PETSC_DIR=${PETSC_DIR}
          LIBMESH_DIR=${LIBMESH_DIR}
          WASP_DIR=${WASP_DIR}
          METHOD=${_cardinal_method}
          ${_make_enable_args}
          --
          # unit/Makefile.unit's own default (../Makefile) assumes the
          # plain-Makefile build; here that name is CMake's own generated
          # Makefile instead.
          $(MAKE) -C unit -f Makefile.unit CARDINAL_MAKEFILE=../Makefile.cardinal
  WORKING_DIRECTORY ${CARDINAL_STAGE_DIR}
  # Not DEPENDS cardinal: that would force the entire $(MAKE) -f
  # Makefile.cardinal build to redundantly rerun on every cardinal-unit
  # build (custom targets have no output tracking), on top of
  # unit/Makefile.unit's own already-redundant rebuild of the same
  # dependencies. ${_cardinal_depends} alone still ensures mirror_source and
  # every real dependency are ready first.
  DEPENDS ${_cardinal_depends}
  COMMENT "Building Cardinal's unit tests via unit/Makefile.unit in ${CARDINAL_STAGE_DIR}/unit"
  USES_TERMINAL
  VERBATIM)

# -----------------------------------------------------------------------------
# Installing the app itself. CARDINAL_APP is cardinal-${_cardinal_method} --
# whichever METHOD this configuration actually built. CARDINAL_INSTALL_DIR
# (the dependency staging tree) is internal; neither it nor the app itself
# reach CMAKE_INSTALL_PREFIX without this step.
# -----------------------------------------------------------------------------

# Defaults to CARDINAL_STAGE_DIR/dist, not CARDINAL_INSTALL_DIR itself:
# CardinalInstallApp.cmake always nests the staged tree one level under
# CMAKE_INSTALL_PREFIX, so defaulting to CARDINAL_INSTALL_DIR would ask it
# to copy that directory into its own subdirectory.
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX ${CARDINAL_STAGE_DIR}/dist CACHE PATH
    "Real install prefix for the whole build (app + all dependencies)." FORCE)
endif()

# Copies the staged dependency tree and the app's own needed shared
# libraries into CMAKE_INSTALL_PREFIX, rewriting RPATH (patchelf) on every
# copy so the result is self-contained.
#
# Exposed both as its own cardinal-install target and via CMake's standard
# `install` target (which, unlike ours, doesn't imply a prior build -- so it
# reruns cardinal-install through a nested `cmake --build` to get one).
add_custom_target(cardinal-install
  COMMAND ${CMAKE_COMMAND}
          -DCARDINAL_APP=${CARDINAL_STAGE_DIR}/cardinal-${_cardinal_method}
          -DCARDINAL_STAGE_DIR=${CARDINAL_STAGE_DIR}
          -DCARDINAL_INSTALL_DIR=${CARDINAL_INSTALL_DIR}
          -DCARDINAL_FINAL_INSTALL_DIR=${CMAKE_INSTALL_PREFIX}
          -DCARDINAL_SOURCE_DIR=${CMAKE_SOURCE_DIR}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalInstallApp.cmake
  DEPENDS cardinal
  COMMENT "Installing Cardinal (app + all dependencies) into ${CMAKE_INSTALL_PREFIX}"
  USES_TERMINAL
  VERBATIM)

install(CODE "
  execute_process(
    COMMAND \"${CMAKE_COMMAND}\" --build \"${CMAKE_BINARY_DIR}\" --target cardinal-install
    RESULT_VARIABLE _cardinal_install_rc)
  if(NOT _cardinal_install_rc EQUAL 0)
    message(FATAL_ERROR \"Cardinal: 'cmake --build ... --target cardinal-install' failed\")
  endif()
")

# MOOSE's own large_media submodule (docs images/videos) -- not fetched by
# moose-add (NO_GIT_SUBMODULES), since it's sizeable and irrelevant to
# compiling Cardinal. Fetched lazily, only when the "doc" target below
# actually needs it.
add_custom_target(moose-large-media
  COMMAND git submodule update --init --depth 1 large_media
  WORKING_DIRECTORY ${CARDINAL_STAGE_DIR}/contrib/moose
  DEPENDS moose-add
  COMMENT "Fetching MOOSE's large_media submodule"
  USES_TERMINAL
  VERBATIM)

# -----------------------------------------------------------------------------
# Cardinal's documentation (doc/moosedocs.py). Not ALL (opt-in, like
# cardinal-unit/cardinal-install). Reads from CMAKE_SOURCE_DIR, not
# CARDINAL_STAGE_DIR: MooseDocs needs a real git checkout (moosesqa's SQA/
# requirement-traceability extensions run git commands against it), and
# that's where doc/content/*.md actually lives. Only the already-built
# cardinal-<method> executable itself is read from the build tree.
# -----------------------------------------------------------------------------
add_custom_target(doc
  # doxygen only creates one missing leaf directory for OUTPUT_DIRECTORY;
  # doc-site itself doesn't exist yet at this point.
  COMMAND ${CMAKE_COMMAND} -E make_directory ${CARDINAL_STAGE_DIR}/doc-site
  COMMAND ${CMAKE_COMMAND} -E env
          MOOSE_DIR=${CARDINAL_STAGE_DIR}/contrib/moose
          # Overrides config.yml's/sqa_reports.yml's own ${ROOT_DIR} default
          # (the checkout -- correct for the plain build, wrong here since
          # ROOT_DIR must stay the real checkout above).
          CARDINAL_EXECUTABLE_DIR=${CARDINAL_STAGE_DIR}
          # Keeps doxygen's output in the build tree rather than
          # doc/content/doxygen (the plain build's location).
          CARDINAL_DOXYGEN_OUTPUT_DIR=${CARDINAL_STAGE_DIR}/doc-site/doxygen
          # Without it, mooseutils.find_moose_executable falls back to
          # probing opt/oprof/dbg/devel in order, silently picking the wrong
          # one if more than one exists.
          METHOD=${_cardinal_method}
          --
          # `build`, not `check`: produces the actual rendered site; `check`
          # is a separate SQA-lint command with its own report format.
          # --destination overrides MooseDocs' own default (independent of
          # ROOT_DIR), keeping output in this build tree instead of the
          # invoking user's home directory.
          python3 moosedocs.py build --destination ${CARDINAL_STAGE_DIR}/doc-site
  WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}/doc
  DEPENDS cardinal moose-large-media
  COMMENT "Building Cardinal documentation from ${CMAKE_SOURCE_DIR}/doc"
  USES_TERMINAL
  VERBATIM)
