# cmake -P script: patches MOAB's installed CMake package config (MOABConfig.cmake)
# so MOAB_LIBRARIES never carries leading/trailing whitespace once evaluated.
#
# Built with all optional package libraries off (matching config/moab.mk), MOAB's
# generated config sets
#   set(MOAB_LIBRARIES "-L<prefix>/lib ${MOAB_LIBS} ${MOAB_PACKAGE_LIBS}")
# which, with MOAB_PACKAGE_LIBS empty, evaluates to "-L<prefix>/lib -lMOAB " with a
# literal trailing space (the text itself has no whitespace to regex out -- it only
# appears once the consumer substitutes MOAB_PACKAGE_LIBS). Both DAGMC's and
# double-down's CMakeLists.txt then do target_link_libraries(<tgt> ${MOAB_LIBRARIES}),
# which trips CMake policy CMP0004 ("Libraries linked may not have leading or
# trailing whitespace") -- a hard error.
#
# This is a real bug in MOAB's own CMake export, independent of how MOAB is built.
# Rather than patch the MOAB/DAGMC/double-down submodule sources (out of scope
# here), patch the generated config in place: insert a string(STRIP ...) call right
# after MOAB's set(MOAB_LIBRARIES "...") line (same technique this file already uses
# above on MOAB_PACKAGE_INCLUDES_LIST), so the fix applies at evaluation time
# regardless of what ${MOAB_LIBS}/${MOAB_PACKAGE_LIBS} expand to. Runs after MOAB
# installs and before DAGMC/double-down configure (see moab_fixup in CMakeLists.txt).
#
# Expected -D argument: MOAB_CONFIG (path to the installed MOABConfig.cmake).
cmake_minimum_required(VERSION 3.21)

if(NOT MOAB_CONFIG)
  message(FATAL_ERROR "CardinalFixupMoabConfig.cmake: MOAB_CONFIG is required")
endif()
if(NOT EXISTS "${MOAB_CONFIG}")
  message(FATAL_ERROR "CardinalFixupMoabConfig.cmake: '${MOAB_CONFIG}' does not exist")
endif()

file(READ "${MOAB_CONFIG}" _contents)

if(_contents MATCHES "string\\(STRIP \"\\\${MOAB_LIBRARIES}\" MOAB_LIBRARIES\\)")
  message(STATUS "Cardinal: ${MOAB_CONFIG} already patched; nothing to do")
  return()
endif()

string(REGEX MATCH "set\\(MOAB_LIBRARIES \"[^\"]*\"\\)" _match "${_contents}")
if(NOT _match)
  message(WARNING "Cardinal: could not find 'set(MOAB_LIBRARIES \"...\")' in ${MOAB_CONFIG} -- nothing patched")
  return()
endif()

string(REPLACE "${_match}" "${_match}\nstring(STRIP \"\${MOAB_LIBRARIES}\" MOAB_LIBRARIES)" _contents "${_contents}")
file(WRITE "${MOAB_CONFIG}" "${_contents}")
message(STATUS "Cardinal: patched ${MOAB_CONFIG} to strip whitespace from MOAB_LIBRARIES at evaluation time")
