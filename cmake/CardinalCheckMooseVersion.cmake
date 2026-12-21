cmake_minimum_required(VERSION 3.21)

# Checks the running container against contrib/moose's own pinned
# versioner.yaml requirement. Can't reuse MOOSE's own check
# (scripts/premake.py's Versioner class): it unconditionally runs git
# against the calling app's working directory, which the mirrored build
# tree deliberately isn't, so every check it runs would fail here.
#
# Reimplemented directly instead: moose-dev (the only apptainer package
# Cardinal's build ever runs inside) has never had a build_number, so this
# only needs versioner.yaml's `version:` field for our package -- no
# hashing or git history walk.
if(NOT DEFINED MOOSE_DIR OR MOOSE_DIR STREQUAL "")
  message(FATAL_ERROR "CardinalCheckMooseVersion.cmake: MOOSE_DIR is required")
endif()
if(NOT DEFINED CONTAINER_VERSION_CHECK_FATAL)
  message(FATAL_ERROR "CardinalCheckMooseVersion.cmake: CONTAINER_VERSION_CHECK_FATAL is required")
endif()

set(_library "$ENV{MOOSE_APPTAINER_GENERATOR_LIBRARY}")
set(_current_name "$ENV{MOOSE_APPTAINER_GENERATOR_NAME}")
set(_current_version "$ENV{MOOSE_APPTAINER_GENERATOR_VERSION}")

# No apptainer container, nothing to check (matches premake.py's own guard).
if(_library STREQUAL "")
  return()
endif()

set(_versioner_yaml ${MOOSE_DIR}/scripts/versioner.yaml)
if(NOT EXISTS ${_versioner_yaml})
  return()  # can't determine the required version -- fail open, matching
            # premake.py's own tolerance for an environment it can't check
endif()

# versioner.yaml's packages: block is a flat list of 2-space-indented
# "<name>:" keys, each with 4-space-indented "version:"/"build_number:"
# scalars among its own fields -- find the block for our package, then
# pull those two fields out of it.
file(STRINGS ${_versioner_yaml} _lines)
set(_in_package FALSE)
set(_required_version "")
set(_required_build_number "")
foreach(_line IN LISTS _lines)
  if(_line MATCHES "^  ${_library}:[ \t]*$")
    set(_in_package TRUE)
  elseif(_in_package AND _line MATCHES "^  [A-Za-z0-9_-]+:")
    break()  # the next package's block started
  elseif(_in_package AND _line MATCHES "^    version:[ \t]*(.+)$")
    set(_required_version "${CMAKE_MATCH_1}")
  elseif(_in_package AND _line MATCHES "^    build_number:[ \t]*(.+)$")
    set(_required_build_number "${CMAKE_MATCH_1}")
  endif()
endforeach()

if(_required_version STREQUAL "")
  return()  # package not found, or has no explicit version (hash-based --
            # doesn't apply to moose-dev today); fail open
endif()

set(_required "${_required_version}")
if(NOT _required_build_number STREQUAL "")
  set(_required "${_required}_${_required_build_number}")
endif()

if(_required STREQUAL _current_version)
  return()
endif()

# Matches premake.py's own mismatch message, minus the "loaded module"
# branch: Cardinal's docs only ever reference the oras:// URL directly.
set(_name_base "${_library}")
if(NOT _name_base MATCHES "^moose-")
  set(_name_base "moose-${_name_base}")
endif()
if(_name_base STREQUAL "moose-dev")
  set(_harbor "harbor.hpc.inl.gov")
else()
  set(_harbor "mooseharbor.hpc.inl.gov")
endif()

string(CONCAT _message
  "Container ${_current_name} is currently at version ${_current_version} and the "
  "required version is ${_required}. Before updating the container, make "
  "sure that your version of MOOSE is up to date. You can obtain the "
  "correct container at oras://${_harbor}/${_name_base}/${_current_name}:${_required}.")

if(CONTAINER_VERSION_CHECK_FATAL)
  message(FATAL_ERROR
    "Cardinal: ${_message} Reconfigure with -DCONTAINER_VERSION_CHECK_FATAL=OFF "
    "to downgrade this to a warning instead.")
else()
  message(WARNING "Cardinal: ${_message}")
endif()
