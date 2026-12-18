# cardinal_add_nek5000_tools(<name>
#   LOCAL_PATH  <path under CMAKE_SOURCE_DIR a local checkout, if any, lives at>
#   SOURCE_DIR  <where the checkout must live in the build tree -- Nek5000's
#               tools build in place, so this doubles as the build dir>
#   INSTALL_DIR <bin directory the built tool executables should land in --
#               forwarded as maketools' own "bin_nek_tools">
#   GIT_URL     <clone URL, used only when no local checkout exists>
#   TOOLS       <maketools argument(s), e.g. "core", "all", or a
#               space-separated list of tool names -- see tools/maketools>
#   FC / CC     <compilers>
#   MAXNEL      <maketools' own MAXNEL -- max number of elements a tool like
#               genbox/genmap can be compiled to handle>
#   [DEPENDS ...])
#
# Resolved the same way as a real git submodule (cardinal_add_submodule_dependency)
# -- mirror an in-source checkout if present, else clone -- but isn't one: there's
# no commit to pin (latest Nek5000, not a fixed .gitmodules version) and no CMake
# build to configure, just tools/maketools (a bash script driving per-tool
# Makefiles). So this reimplements just the two tiers that apply:
#   - already checked out under LOCAL_PATH: mirrored into the build tree every
#     build, like a real submodule (CardinalMirrorSubmodule.cmake already handles a
#     plain, non-submodule .git directory).
#   - otherwise: a plain shallow clone of the current default-branch tip.
#     ExternalProject's native GIT_REPOSITORY/GIT_TAG is fine here (unlike
#     CardinalGitFetchBySha.cmake, used for pinned submodules that might be
#     unreachable from any branch) since we always want the current tip.
#     UPDATE_DISCONNECTED makes it a true one-time clone -- silently re-fetching a
#     moving "latest" on every build would make the tools' version depend on when
#     you last built, not a deliberate choice (delete the build tree to pick up a
#     newer Nek5000, as with every other dependency here).
#
# maketools builds in place under SOURCE_DIR/tools (relative paths baked into the
# script), so BINARY_DIR points there directly instead of a separate build tree.
# Its own per-tool Makefiles don't properly no-op when unchanged (e.g.
# tools/genbox/makefile's "genbox" target names a file that's never actually
# created there -- the recipe writes to $(prefix)/genbox instead -- so it can never
# be seen as up to date); rather than fight that upstream, BUILD_ALWAYS is accepted
# as this dependency's normal cost, same as the MOOSE prereq scripts' `--fast` step
# -- these tools relink in well under a second.
include_guard(GLOBAL)
include(ExternalProject)
include(CardinalDependency)

function(cardinal_add_nek5000_tools name)
  set(oneValueArgs LOCAL_PATH SOURCE_DIR INSTALL_DIR GIT_URL TOOLS FC CC MAXNEL)
  set(multiValueArgs DEPENDS)
  cmake_parse_arguments(DEP "" "${oneValueArgs}" "${multiValueArgs}" ${ARGN})

  cardinal_submodule_populated(${DEP_LOCAL_PATH} _populated MARKER_FILE tools/maketools)

  set(_prefix ${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/${name}-prefix)

  # bash -c, not a bare BUILD_COMMAND list: maketools takes its tool selection as
  # separate positional words (e.g. "core", or "genbox genmap"), and DEP_TOOLS is a
  # single possibly multi-word string -- a shell splits that the same way a user
  # typing `./maketools <TOOLS>` by hand would get.
  set(_build_cmd bash -c
    "mkdir -p '${DEP_INSTALL_DIR}' && bash maketools ${DEP_TOOLS}")

  if(_populated)
    set(_in_source_dir ${CMAKE_SOURCE_DIR}/${DEP_LOCAL_PATH})
    message(STATUS "Cardinal: '${DEP_LOCAL_PATH}' found checked out in-source; mirroring into the build tree for ${name}")

    set(_sync_cmd ${CMAKE_COMMAND}
      -DIN_SOURCE_DIR=${_in_source_dir}
      -DDEST_DIR=${DEP_SOURCE_DIR}
      -P ${CMAKE_CURRENT_FUNCTION_LIST_DIR}/CardinalMirrorSubmodule.cmake)
    ExternalProject_Add(${name}
      PREFIX                  ${_prefix}
      SOURCE_DIR              ${DEP_SOURCE_DIR}
      BINARY_DIR              ${DEP_SOURCE_DIR}/tools
      DOWNLOAD_COMMAND        ${_sync_cmd}
      UPDATE_COMMAND          ${_sync_cmd}
      CONFIGURE_COMMAND       ${CMAKE_COMMAND} -E true
      BUILD_COMMAND           ${CMAKE_COMMAND} -E env
                                FC=${DEP_FC} CC=${DEP_CC} MAXNEL=${DEP_MAXNEL}
                                bin_nek_tools=${DEP_INSTALL_DIR}
                                -- ${_build_cmd}
      BUILD_ALWAYS            TRUE
      INSTALL_COMMAND         ${CMAKE_COMMAND} -E true
      DEPENDS                 ${DEP_DEPENDS}
      STEP_TARGETS            download;build
      USES_TERMINAL_DOWNLOAD  TRUE
      USES_TERMINAL_BUILD     TRUE)
  else()
    message(STATUS "Cardinal: '${DEP_LOCAL_PATH}' not present in-source; ${name} will be cloned from ${DEP_GIT_URL} (latest) directly into the build tree")

    ExternalProject_Add(${name}
      PREFIX                  ${_prefix}
      SOURCE_DIR              ${DEP_SOURCE_DIR}
      BINARY_DIR              ${DEP_SOURCE_DIR}/tools
      GIT_REPOSITORY          ${DEP_GIT_URL}
      GIT_TAG                 master
      GIT_SHALLOW             TRUE
      GIT_PROGRESS            TRUE
      # "" (fetch no submodules), not the default: Nek5000's own .gitmodules pulls
      # in the whole separate NekExamples repo -- irrelevant to building tools/.
      GIT_SUBMODULES          ""
      UPDATE_DISCONNECTED     TRUE
      CONFIGURE_COMMAND       ${CMAKE_COMMAND} -E true
      BUILD_COMMAND           ${CMAKE_COMMAND} -E env
                                FC=${DEP_FC} CC=${DEP_CC} MAXNEL=${DEP_MAXNEL}
                                bin_nek_tools=${DEP_INSTALL_DIR}
                                -- ${_build_cmd}
      BUILD_ALWAYS            TRUE
      INSTALL_COMMAND         ${CMAKE_COMMAND} -E true
      DEPENDS                 ${DEP_DEPENDS}
      STEP_TARGETS            download;build
      USES_TERMINAL_DOWNLOAD  TRUE
      USES_TERMINAL_BUILD     TRUE)
  endif()
endfunction()
