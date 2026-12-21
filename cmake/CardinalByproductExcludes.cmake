# Shared rsync --exclude list for build byproducts a MOOSE-style Makefile
# build scatters next to its sources instead of a separate build directory.
#
# `*.so.[0-9]*`, not `*.so.*`: rsync matches the whole filename, so a
# trailing `*` right after ".so" would match any filename merely containing
# ".so".
set(CARDINAL_BYPRODUCT_EXCLUDES
  --exclude=.libs
  --exclude=*.la
  --exclude=*.lo
  --exclude=*.o
  --exclude=*.a
  --exclude=*.so
  --exclude=*.so.[0-9]*
  --exclude=*.dylib
  --exclude=*.d
  --exclude=*Revision.h)
