# Two independent container checks, each with its own FATAL/warning option: ignoring a
# stale MOOSE version pin is plausibly fine (premake.py itself only ever warns, never
# fails, on this), but a build tree disagreeing with the container it was configured
# under means its compiler paths and other environment-derived settings likely belong
# to a *different* container -- an easy way to silently corrupt a build, and unlikely
# to ever be intentional.
#   * cardinal-check-container (CardinalCheckContainer.cmake, below): the running
#     container vs. the one this build tree was configured under.
#   * moose-check-container (CardinalCheckMooseVersion.cmake, defined alongside the
#     "moose" target in CMakeLists.txt): the running container vs. what
#     contrib/moose's versioner.yaml says it should be -- MOOSE's native build does
#     this in premake.py, but that check is disabled here (see that file), so this
#     reimplements it with real teeth.
option(CONTAINER_DRIFT_CHECK_FATAL
  "FATAL_ERROR (rather than just a warning) when the running apptainer \
container doesn't match the one this build tree was configured under" ON)
option(CONTAINER_VERSION_CHECK_FATAL
  "FATAL_ERROR (rather than just a warning) when the running apptainer \
container doesn't match what MOOSE's own versioner.py says the pinned \
contrib/moose commit requires" ON)

# Snapshot the container identity at *configure* time, compared again at *build*
# time (cardinal-check-container, below) to catch the tree being built under a
# different container than it was configured under. CACHE INTERNAL: pure bookkeeping
# (not user-facing, doesn't show up in ccmake) that persists across reconfigures that
# don't re-list it -- see CardinalCheckContainer.cmake for why that's the comparison
# that matters.
if(NOT DEFINED CARDINAL_CONFIGURE_CONTAINER_NAME)
  set(CARDINAL_CONFIGURE_CONTAINER_NAME "$ENV{MOOSE_APPTAINER_GENERATOR_NAME}"
    CACHE INTERNAL "Container name recorded at configure time")
  set(CARDINAL_CONFIGURE_CONTAINER_VERSION "$ENV{MOOSE_APPTAINER_GENERATOR_VERSION}"
    CACHE INTERNAL "Container version recorded at configure time")
endif()

# Checks the running container against the one this tree was configured under --
# see CardinalCheckContainer.cmake for the full story. Has no DEPENDS of its own
# (unlike moose-check-container, doesn't need contrib/moose) and is instead added
# as a DEPENDS of every other target with none of its own -- mirror_source,
# moose-add, nuclear_data, nek_ci -- making it unconditionally the first thing any
# build does.
add_custom_target(cardinal-check-container
  COMMAND ${CMAKE_COMMAND} -DCONTAINER_DRIFT_CHECK_FATAL=${CONTAINER_DRIFT_CHECK_FATAL}
          -DCONFIGURE_CONTAINER_NAME=${CARDINAL_CONFIGURE_CONTAINER_NAME}
          -DCONFIGURE_CONTAINER_VERSION=${CARDINAL_CONFIGURE_CONTAINER_VERSION}
          -P ${CMAKE_SOURCE_DIR}/cmake/CardinalCheckContainer.cmake
  COMMENT "Cardinal: checking the running container against configure time"
  VERBATIM)
