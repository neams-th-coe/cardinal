cmake_minimum_required(VERSION 3.21)

# Detects a container swapped out from under an already-configured build tree (e.g. a
# persistent apptainer sandbox rebuilt in place, or reused under a different .sif).
# Compiler paths and other environment-derived settings (HDF5_ROOT, LIBMESH_DIR,
# PETSC_DIR, ...) are cached at configure time and won't refresh on a plain
# reconfigure, so a swapped container can build against a stale mix of paths --
# often surfacing as a confusing failure deep in a dependency's build rather than a
# clear container mismatch (see doc/content/cmake_details.md, "Container checks").
# Separate from CardinalCheckMooseVersion.cmake's version-pin check: that compares
# contrib/moose's pin against the running container; this compares the running
# container against what this build tree was configured under.
#
# MOOSE_APPTAINER_GENERATOR_NAME/_VERSION are set by released MOOSE apptainer images;
# this check is a silent no-op (empty-vs-empty) outside any container.
#
# Invoked as a standalone `cardinal-check-container` custom target (CMakeLists.txt)
# with no OUTPUT/BYPRODUCTS, so it always reruns -- not just at configure time. Needs
# nothing else to exist first, so every other target DEPENDS on it directly, making it
# unconditionally the first thing any build does.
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
