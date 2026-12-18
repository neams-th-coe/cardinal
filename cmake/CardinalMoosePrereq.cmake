include_guard(GLOBAL)
include(ExternalProject)

# cardinal_add_moose_prereq(<name>
#   SCRIPT     <absolute path to contrib/moose/scripts/update_and_rebuild_*.sh>
#   SOURCE_DIR <the dependency's natural in-tree location, e.g. <moose>/petsc --
#              informational only; the script decides where it operates>
#   ENV        <VAR=value ...>       # exported for both CONFIGURE and BUILD
#   [SCRIPT_ARGS <extra args, CONFIGURE (full run) only>]
#   [DEPENDS ...])
#
# These scripts couple configure+build in one call by default, but ExternalProject
# tracks them as independent steps with independent staleness. Deliberately split:
#   - CONFIGURE_COMMAND = the full (non-`--fast`) script: wipes and
#     reconfigures+rebuilds from scratch, including fetching the dependency's own
#     MOOSE-nested submodule (petsc/libmesh/wasp) if not already populated.
#   - BUILD_COMMAND = the `--fast` invocation (build+install only, no configure/fetch),
#     with BUILD_ALWAYS so it reruns every `cmake --build` -- cheap when nothing
#     changed, but picks up a hand-edit to the dependency's source without a full
#     reconfigure.
#   - INSTALL_COMMAND = no-op: both of the above already install internally.
#   - DOWNLOAD_COMMAND = no-op: the script handles its own submodule fetch.
function(cardinal_add_moose_prereq name)
  set(oneValueArgs SCRIPT SOURCE_DIR)
  set(multiValueArgs ENV SCRIPT_ARGS DEPENDS)
  cmake_parse_arguments(DEP "" "${oneValueArgs}" "${multiValueArgs}" ${ARGN})

  set(_prefix ${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/${name}-prefix)

  ExternalProject_Add(${name}
    PREFIX              ${_prefix}
    SOURCE_DIR          ${DEP_SOURCE_DIR}
    BINARY_DIR          ${DEP_SOURCE_DIR}
    DOWNLOAD_COMMAND    ${CMAKE_COMMAND} -E true
    CONFIGURE_COMMAND   ${CMAKE_COMMAND} -E env ${DEP_ENV} --
                        bash ${DEP_SCRIPT} ${DEP_SCRIPT_ARGS}
    BUILD_COMMAND       ${CMAKE_COMMAND} -E env ${DEP_ENV} --
                        bash ${DEP_SCRIPT} --fast
    BUILD_ALWAYS        TRUE
    INSTALL_COMMAND     ${CMAKE_COMMAND} -E true
    DEPENDS             ${DEP_DEPENDS}
    STEP_TARGETS        configure;build
    USES_TERMINAL_CONFIGURE TRUE
    USES_TERMINAL_BUILD     TRUE)
endfunction()
