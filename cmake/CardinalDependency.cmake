include_guard(GLOBAL)
include(ExternalProject)

# cardinal_gitmodule_url()/cardinal_gitmodule_commit() (below) read a submodule's
# pin from the git index, not a tracked file CMake otherwise watches -- so watch the
# index itself here, forcing a reconfigure (and so picking up a changed pin) after
# any checkout/merge/pull that moves it.
if(EXISTS ${CMAKE_SOURCE_DIR}/.git/index)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/.git/index)
endif()

# cardinal_gitmodule_url(<relative submodule path> <out var>)
#
# Looks up the URL recorded for a submodule in .gitmodules. Section names in
# Cardinal's .gitmodules are the submodule path itself (e.g.
# `[submodule "contrib/nekRS"]`), so the path can be used directly as the
# config key's subsection.
function(cardinal_gitmodule_url path out_var)
  execute_process(
    COMMAND git config -f ${CMAKE_SOURCE_DIR}/.gitmodules --get submodule.${path}.url
    OUTPUT_VARIABLE _url
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE _rc
    ERROR_QUIET)
  if(_rc EQUAL 0)
    set(${out_var} ${_url} PARENT_SCOPE)
  else()
    set(${out_var} "" PARENT_SCOPE)
  endif()
endfunction()

# cardinal_gitmodule_commit(<relative submodule path> <out var>)
#
# Looks up the commit pinned in Cardinal's git index (the gitlink entry), so
# ExternalProject's GIT_TAG stays derived from .gitmodules/the index rather than
# hand-copied into CMake. Reads the index entry (`git rev-parse :<path>`), not HEAD's
# -- so `git update-index --cacheinfo 160000,<sha>,<path>` alone (no commit, no
# submodule checkout) lets a developer try a different pin and have the next build
# pick it up, via the .git/index watch above. Identical to HEAD whenever nothing's
# staged for this path.
function(cardinal_gitmodule_commit path out_var)
  execute_process(
    COMMAND git -C ${CMAKE_SOURCE_DIR} rev-parse :${path}
    OUTPUT_VARIABLE _sha
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE _rc
    ERROR_QUIET)
  if(_rc EQUAL 0 AND _sha MATCHES "^[0-9a-f]+$")
    set(${out_var} ${_sha} PARENT_SCOPE)
  else()
    set(${out_var} "" PARENT_SCOPE)
  endif()
endfunction()

# cardinal_submodule_populated(<relative submodule path> <out var> [MARKER_FILE <relative path>])
#
# True if the submodule is actually checked out (not an empty/absent placeholder).
# Keyed off MARKER_FILE existing under that path -- default CMakeLists.txt, the same
# file each CMake-based dependency's own config/*.mk rule already keys its build off
# of. MOOSE has no top-level CMakeLists.txt, so callers handling it pass a marker
# specific to it instead.
function(cardinal_submodule_populated path out_var)
  set(oneValueArgs MARKER_FILE)
  cmake_parse_arguments(ARG "" "${oneValueArgs}" "" ${ARGN})
  if(NOT ARG_MARKER_FILE)
    set(ARG_MARKER_FILE CMakeLists.txt)
  endif()
  if(EXISTS ${CMAKE_SOURCE_DIR}/${path}/${ARG_MARKER_FILE})
    set(${out_var} TRUE PARENT_SCOPE)
  else()
    set(${out_var} FALSE PARENT_SCOPE)
  endif()
endfunction()

# cardinal_add_submodule_dependency(<name>
#   SUBMODULE_PATH <path to the submodule, relative to CMAKE_SOURCE_DIR>
#   SOURCE_DIR     <where the dependency's source must live in the build tree>
#   BINARY_DIR     <where the dependency's own CMake build happens>
#   INSTALL_DIR    <shared install prefix>
#   CMAKE_ARGS     <args forwarded to the dependency's own CMake configure>
#   [MARKER_FILE <relative path>]  # see cardinal_submodule_populated
#   [NO_BUILD]           # source-only, no configure/build/install (e.g. MOOSE,
#                        # which Cardinal's own Makefile compiles directly)
#   [NO_GIT_SUBMODULES]  # tier 3 (clone) only: skip the dependency's own nested
#                        # submodules (e.g. MOOSE's unused libmesh/petsc/wasp copies)
#   [DEPENDS ...])
#
# Three-tier resolution (tier 1, pre-built installs, is handled by the caller):
#   2. Already checked out in-source: mirror into SOURCE_DIR, resynced on every
#      build via ExternalProject's DOWNLOAD/UPDATE steps.
#   3. Otherwise: clone straight into SOURCE_DIR from .gitmodules' URL/pinned
#      commit; the source tree is never touched.
# Either way, the dependency's own CMake configure/build/install (when not
# NO_BUILD) happens entirely under the CMake build tree.
#
# NO_BUILD/NO_GIT_SUBMODULES implementation note: CMake unquoted-expands an empty
# string ("") inside a list variable unreliably, so CONFIGURE/BUILD/INSTALL_COMMAND
# use a real no-op (`${CMAKE_COMMAND} -E true`) instead, and GIT_SUBMODULES "" is
# written literally at each call site below rather than forwarded through a variable.
function(cardinal_add_submodule_dependency name)
  set(options NO_BUILD NO_GIT_SUBMODULES)
  set(oneValueArgs SUBMODULE_PATH SOURCE_DIR BINARY_DIR INSTALL_DIR MARKER_FILE)
  set(multiValueArgs CMAKE_ARGS DEPENDS)
  cmake_parse_arguments(DEP "${options}" "${oneValueArgs}" "${multiValueArgs}" ${ARGN})

  set(_marker_args "")
  if(DEP_MARKER_FILE)
    set(_marker_args MARKER_FILE ${DEP_MARKER_FILE})
  endif()
  cardinal_submodule_populated(${DEP_SUBMODULE_PATH} _populated ${_marker_args})

  # ExternalProject's own bookkeeping (stamp files, helper scripts -- nothing a user
  # needs to look at) defaults to <name>-prefix next to the build root. Tuck it
  # inside CMakeFiles/ instead, alongside CMake's own generated per-target bookkeeping.
  set(_prefix ${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/${name}-prefix)

  set(_no_build_args "")
  if(DEP_NO_BUILD)
    set(_no_build_args
      CONFIGURE_COMMAND ${CMAKE_COMMAND} -E true
      BUILD_COMMAND     ${CMAKE_COMMAND} -E true
      INSTALL_COMMAND   ${CMAKE_COMMAND} -E true)
  endif()

  if(_populated)
    set(_in_source_dir ${CMAKE_SOURCE_DIR}/${DEP_SUBMODULE_PATH})
    message(STATUS "Cardinal: '${DEP_SUBMODULE_PATH}' found checked out in-source; mirroring into the build tree for ${name}")

    # rsync -rlpgo --update, matching mirror_source in CMakeLists.txt (mtime-based
    # skip-if-unchanged, without -t so the destination gets the real copy time rather
    # than a possibly-stale source mtime). No --delete: MOOSE's NO_BUILD sources get
    # compiled in place by Cardinal's Makefile, so a generated file absent from the
    # pristine submodule (e.g. MooseRevision.h) must not be deleted.
    #
    # Delegated to CardinalMirrorSubmodule.cmake rather than a bare rsync command, so
    # it can also repair the mirrored copy's own git metadata -- a submodule's .git
    # is a gitlink pointing outside the build tree, and MOOSE's on-demand
    # libmesh/petsc/wasp fetch and OpenMC's vendored-submodule fetch both run
    # `git submodule update --init` from inside the mirrored copy (see that script).
    set(_sync_cmd ${CMAKE_COMMAND}
      -DIN_SOURCE_DIR=${_in_source_dir}
      -DDEST_DIR=${DEP_SOURCE_DIR}
      -P ${CMAKE_CURRENT_FUNCTION_LIST_DIR}/CardinalMirrorSubmodule.cmake)
    ExternalProject_Add(${name}
      PREFIX                  ${_prefix}
      SOURCE_DIR             ${DEP_SOURCE_DIR}
      BINARY_DIR              ${DEP_BINARY_DIR}
      DOWNLOAD_COMMAND        ${_sync_cmd}
      UPDATE_COMMAND          ${_sync_cmd}
      CMAKE_ARGS              ${DEP_CMAKE_ARGS}
      INSTALL_DIR             ${DEP_INSTALL_DIR}
      DEPENDS                 ${DEP_DEPENDS}
      ${_no_build_args}
      STEP_TARGETS            download;configure;build;install
      USES_TERMINAL_DOWNLOAD  TRUE
      USES_TERMINAL_BUILD     TRUE
      USES_TERMINAL_INSTALL   TRUE)
  else()
    cardinal_gitmodule_url(${DEP_SUBMODULE_PATH} _url)
    cardinal_gitmodule_commit(${DEP_SUBMODULE_PATH} _commit)
    if(NOT _url OR NOT _commit)
      message(FATAL_ERROR
        "Cardinal: could not determine the git URL/pinned commit for "
        "submodule '${DEP_SUBMODULE_PATH}' from .gitmodules / the git "
        "index -- is this a git checkout of Cardinal?")
    endif()
    message(STATUS "Cardinal: '${DEP_SUBMODULE_PATH}' not present in-source; ${name} will be cloned from ${_url} @ ${_commit} directly into the build tree")

    # ExternalProject's own GIT_REPOSITORY/GIT_TAG, matching
    # scripts/get-dependencies.sh's plain `git submodule update --init` (no --depth).
    # GIT_SUBMODULES "" (only with NO_GIT_SUBMODULES) opts out of the default "update
    # every submodule, recursively" behavior. See CardinalGitFetchBySha.cmake and
    # cmake_details.md for the custom fetch mechanism this replaces.
    set(_git_submodules_args "")
    if(DEP_NO_GIT_SUBMODULES)
      set(_git_submodules_args GIT_SUBMODULES "")
    endif()
    ExternalProject_Add(${name}
      PREFIX                  ${_prefix}
      SOURCE_DIR              ${DEP_SOURCE_DIR}
      BINARY_DIR              ${DEP_BINARY_DIR}
      GIT_REPOSITORY          ${_url}
      GIT_TAG                 ${_commit}
      ${_git_submodules_args}
      CMAKE_ARGS              ${DEP_CMAKE_ARGS}
      INSTALL_DIR             ${DEP_INSTALL_DIR}
      DEPENDS                 ${DEP_DEPENDS}
      ${_no_build_args}
      STEP_TARGETS            download;configure;build;install
      USES_TERMINAL_DOWNLOAD  TRUE
      USES_TERMINAL_BUILD     TRUE
      USES_TERMINAL_INSTALL   TRUE)
  endif()
endfunction()
