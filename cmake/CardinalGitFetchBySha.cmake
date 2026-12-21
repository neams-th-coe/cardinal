# NOT CURRENTLY USED -- cardinal_add_submodule_dependency's tier-3 clone
# path now uses ExternalProject's built-in GIT_REPOSITORY/GIT_TAG support
# instead. Kept here in case that needs revisiting.
#
# Fetches one exact commit by SHA (`git fetch <url> <sha>`), which some git
# servers honor even for a commit unreachable from any branch/tag -- unlike
# a plain `git clone` + `git checkout <sha>`. Only helps while that commit
# object still exists upstream, though; pinning to a commit reachable from a
# real branch is the actual fix.
#
# Expected -D arguments: GIT_REPOSITORY, GIT_TAG, SOURCE_DIR, INIT_SUBMODULES (TRUE/FALSE).
cmake_minimum_required(VERSION 3.21)

if(NOT GIT_REPOSITORY OR NOT GIT_TAG OR NOT SOURCE_DIR)
  message(FATAL_ERROR "CardinalGitFetchBySha.cmake: GIT_REPOSITORY, GIT_TAG, and SOURCE_DIR are required")
endif()

file(REMOVE_RECURSE "${SOURCE_DIR}")
file(MAKE_DIRECTORY "${SOURCE_DIR}")

execute_process(
  COMMAND git init -q .
  WORKING_DIRECTORY "${SOURCE_DIR}"
  RESULT_VARIABLE _rc)
if(_rc)
  message(FATAL_ERROR "Cardinal: failed to 'git init' in '${SOURCE_DIR}'")
endif()

# A real `origin` remote (not a bare-URL fetch) matters: a submodule's own
# .gitmodules can use a relative URL (MOOSE's does, e.g.
# "../../libMesh/libmesh"), resolved relative to the parent repo's origin
# URL. With no origin configured, git falls back to a bogus local
# filesystem path instead (observed: "repository '<up-two-dirs>/libMesh/
# libmesh' does not exist").
execute_process(
  COMMAND git remote add origin "${GIT_REPOSITORY}"
  WORKING_DIRECTORY "${SOURCE_DIR}"
  RESULT_VARIABLE _rc)
if(_rc)
  message(FATAL_ERROR "Cardinal: failed to add remote 'origin' -> '${GIT_REPOSITORY}' in '${SOURCE_DIR}'")
endif()

# --depth 1: we only ever need this exact commit, not its history.
execute_process(
  COMMAND git fetch -q --depth 1 origin "${GIT_TAG}"
  WORKING_DIRECTORY "${SOURCE_DIR}"
  RESULT_VARIABLE _rc)
if(_rc)
  message(FATAL_ERROR "Cardinal: failed to fetch '${GIT_TAG}' from '${GIT_REPOSITORY}'")
endif()

# --detach: matches ExternalProject's own gitclone.cmake, which clones with
# `advice.detachedHead=false` -- we're pinned to a commit, not a branch.
execute_process(
  COMMAND git checkout -q --detach FETCH_HEAD --
  WORKING_DIRECTORY "${SOURCE_DIR}"
  RESULT_VARIABLE _rc)
if(_rc)
  message(FATAL_ERROR "Cardinal: failed to checkout FETCH_HEAD ('${GIT_TAG}') in '${SOURCE_DIR}'")
endif()

if(INIT_SUBMODULES)
  execute_process(
    COMMAND git submodule update --init --recursive
    WORKING_DIRECTORY "${SOURCE_DIR}"
    RESULT_VARIABLE _rc)
  if(_rc)
    message(FATAL_ERROR "Cardinal: failed to update submodules in '${SOURCE_DIR}'")
  endif()
endif()
