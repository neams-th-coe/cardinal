# Two independent container checks, each with its own FATAL/warning option:
#   * cardinal-check-container (below): running container vs. the one this
#     build tree was configured under -- drift here risks silently
#     corrupting a build with a stale mix of compiler paths and other
#     environment-derived settings.
#   * moose-check-container (CMakeLists.txt, alongside the "moose" target):
#     running container vs. what contrib/moose's versioner.yaml requires.
option(CONTAINER_DRIFT_CHECK_FATAL
  "FATAL_ERROR (rather than just a warning) when the running apptainer \
container doesn't match the one this build tree was configured under" ON)
option(CONTAINER_VERSION_CHECK_FATAL
  "FATAL_ERROR (rather than just a warning) when the running apptainer \
container doesn't match what MOOSE's own versioner.py says the pinned \
contrib/moose commit requires" ON)

# Snapshots the container identity at configure time, compared again at
# build time by cardinal-check-container below. CACHE INTERNAL: pure
# bookkeeping (not user-facing), persists across reconfigures that don't
# re-list it.
if(NOT DEFINED CARDINAL_CONFIGURE_CONTAINER_NAME)
  set(CARDINAL_CONFIGURE_CONTAINER_NAME "$ENV{MOOSE_APPTAINER_GENERATOR_NAME}"
    CACHE INTERNAL "Container name recorded at configure time")
  set(CARDINAL_CONFIGURE_CONTAINER_VERSION "$ENV{MOOSE_APPTAINER_GENERATOR_VERSION}"
    CACHE INTERNAL "Container version recorded at configure time")
endif()

# No DEPENDS of its own, and added as a DEPENDS of every other target with
# none of its own (mirror_source, moose-add, nuclear_data, nek_ci) --
# making it unconditionally the first thing any build does.
add_custom_target(cardinal-check-container
  COMMAND ${CMAKE_COMMAND} -DCONTAINER_DRIFT_CHECK_FATAL=${CONTAINER_DRIFT_CHECK_FATAL}
          -DCONFIGURE_CONTAINER_NAME=${CARDINAL_CONFIGURE_CONTAINER_NAME}
          -DCONFIGURE_CONTAINER_VERSION=${CARDINAL_CONFIGURE_CONTAINER_VERSION}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalCheckContainer.cmake
  COMMENT "Cardinal: checking the running container against configure time"
  VERBATIM)
