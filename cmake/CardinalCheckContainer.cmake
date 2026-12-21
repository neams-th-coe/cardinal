cmake_minimum_required(VERSION 3.21)

# Catches a container swapped out from under an already-configured build
# tree (e.g. a persistent sandbox rebuilt in place, or a different .sif)
# before it surfaces as a confusing failure deep in some dependency's
# build instead of a clear container mismatch.
#
# Separate from CardinalCheckMooseVersion.cmake: that compares contrib/
# moose's pin against the running container; this compares the running
# container against what this build tree was configured under.
#
# A silent no-op (empty-vs-empty) outside any container.
if(NOT DEFINED CONTAINER_DRIFT_CHECK_FATAL)
  message(FATAL_ERROR "CardinalCheckContainer.cmake: CONTAINER_DRIFT_CHECK_FATAL is required")
endif()
# CONFIGURE_CONTAINER_NAME/VERSION default to empty (not given, e.g. standalone testing).
if(NOT DEFINED CONFIGURE_CONTAINER_NAME)
  set(CONFIGURE_CONTAINER_NAME "")
endif()
if(NOT DEFINED CONFIGURE_CONTAINER_VERSION)
  set(CONFIGURE_CONTAINER_VERSION "")
endif()

set(_current_name "$ENV{MOOSE_APPTAINER_GENERATOR_NAME}")
set(_current_version "$ENV{MOOSE_APPTAINER_GENERATOR_VERSION}")

# Empty-to-empty is the only silent case -- also fires for a tree configured outside
# any container that's now built inside one (or vice versa), since that's the same drift.
if(_current_name STREQUAL CONFIGURE_CONTAINER_NAME AND
   _current_version STREQUAL CONFIGURE_CONTAINER_VERSION)
  return()
endif()

if(CONFIGURE_CONTAINER_NAME STREQUAL "")
  set(_configured_as "no container")
else()
  set(_configured_as "'${CONFIGURE_CONTAINER_NAME}' (version ${CONFIGURE_CONTAINER_VERSION})")
endif()
if(_current_name STREQUAL "")
  set(_building_as "no container")
else()
  set(_building_as "'${_current_name}' (version ${_current_version})")
endif()

string(CONCAT _drift_message
  "This build tree was configured under ${_configured_as} but is now "
  "building under ${_building_as}. Compiler paths and other environment-"
  "derived settings (HDF5_ROOT, LIBMESH_DIR, PETSC_DIR, ...) were "
  "captured at configure time -- and, like this recorded container "
  "identity itself, are cached, sticky CMake variables that a plain "
  "reconfigure won't refresh. Start a fresh build tree against the "
  "current container instead.")

if(CONTAINER_DRIFT_CHECK_FATAL)
  message(FATAL_ERROR
    "Cardinal: ${_drift_message} Reconfigure with -DCONTAINER_DRIFT_CHECK_FATAL=OFF "
    "to downgrade this to a warning instead.")
else()
  message(WARNING "Cardinal: ${_drift_message}")
endif()
