# Build-time check that the ambient METHOD env var, if set, still matches
# what this build was configured for -- e.g. `METHOD=opt cmake --build
# build` on a dbg-configured tree would otherwise silently keep building
# dbg.
#
# Expected -D argument: CARDINAL_METHOD (the METHOD this build was configured for).
cmake_minimum_required(VERSION 3.21)

if(NOT DEFINED CARDINAL_METHOD OR CARDINAL_METHOD STREQUAL "")
  message(FATAL_ERROR "CardinalCheckMethod.cmake: CARDINAL_METHOD is required")
endif()

if(DEFINED ENV{METHOD} AND NOT "$ENV{METHOD}" STREQUAL "" AND
   NOT "$ENV{METHOD}" STREQUAL "${CARDINAL_METHOD}")
  message(FATAL_ERROR
    "Cardinal: METHOD=$ENV{METHOD} in the environment does not match "
    "METHOD=${CARDINAL_METHOD}, which this build was configured for. "
    "METHOD is fixed at 'cmake' *configure* time (see CMakeLists.txt), not "
    "at 'cmake --build'/'make' time, so changing it here alone has no "
    "effect on the build that's about to run. Re-run 'cmake <build-dir>' "
    "(with the new METHOD in the environment, or a corresponding "
    "-DCMAKE_BUILD_TYPE=...) to actually change it, or unset METHOD to "
    "build ${CARDINAL_METHOD} as configured.")
endif()
