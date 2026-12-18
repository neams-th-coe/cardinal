# NOT CURRENTLY USED -- cardinal_add_submodule_dependency's tier-3 clone path
# (CardinalDependency.cmake) now uses ExternalProject's built-in GIT_REPOSITORY/
# GIT_TAG support instead, matching scripts/get-dependencies.sh's plain
# `git submodule update --init`. Kept here in case that needs revisiting.
#
# This script fetches one exact commit by SHA (`git fetch <url> <sha>`), which some
# git servers honor even for a commit unreachable from any branch/tag -- unlike a
# plain `git clone` + `git checkout <sha>`. That only helps while the unreachable
# commit object still exists upstream, though; it's always at some risk of being
# garbage-collected. Pinning to a commit reachable from a real branch is the actual
# fix -- see doc/content/cmake_details.md.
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
# .gitmodules can use a relative URL (MOOSE's does, e.g. "../../libMesh/libmesh"),
# resolved relative to the parent repo's origin URL. With no origin configured, git
# falls back to the local filesystem path instead, silently producing a bogus path
# (observed directly: "repository '<up-two-dirs>/libMesh/libmesh' does not exist").
# Fetch from the named remote so relative submodule resolution works like a normal
# `git clone`.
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
