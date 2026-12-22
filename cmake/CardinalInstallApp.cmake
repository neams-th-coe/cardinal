# Installs Cardinal (cardinal-<method>, the MOOSE libraries it links, and
# nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/XDG/nuclear_data) into
# CARDINAL_FINAL_INSTALL_DIR as a self-contained, relocatable install that
# keeps working after CARDINAL_STAGE_DIR (the build tree) is deleted.
#
# A plain copy isn't enough: every ELF file's own RPATH is a list of
# absolute paths into CARDINAL_STAGE_DIR, and it isn't transitive -- the
# loader only consults the RPATH of the object doing the lookup, not the
# top-level executable's. So every copy needs its own RPATH rewritten too,
# or it reaches back into the (deleted) build tree as soon as the loader
# resolves a second-level dependency.
#
# Two steps:
#   1. CARDINAL_INSTALL_DIR's staged tree (nekRS/OpenMC/MOAB/Embree/
#      double-down/DAGMC/XDG/nuclear_data, already merged into one shared
#      prefix) is copied wholesale into CARDINAL_FINAL_INSTALL_DIR/install
#      -- its own subdirectory, since it's a merge of seven independent
#      install trees that would otherwise bury cardinal-opt in unrelated
#      files.
#   2. cardinal-opt and the MOOSE framework/module libraries it needs --
#      which have no install step of their own -- go directly into
#      CARDINAL_FINAL_INSTALL_DIR's own bin/lib/share, not nested under
#      install/: MOOSE's own installed-data-file lookup requires the app
#      to sit directly under the real prefix.
#
# Expected -D arguments:
#   CARDINAL_APP               - path to the built cardinal-<method> executable
#   CARDINAL_STAGE_DIR         - the build tree root (CMAKE_BINARY_DIR)
#   CARDINAL_INSTALL_DIR       - nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/
#                                 XDG/nuclear_data's fixed staging location
#   CARDINAL_FINAL_INSTALL_DIR - the real, user-facing install prefix
#                                 (CMAKE_INSTALL_PREFIX)
#   CARDINAL_SOURCE_DIR        - the Cardinal checkout CMake was configured from
cmake_minimum_required(VERSION 3.21)

foreach(_required CARDINAL_APP CARDINAL_STAGE_DIR CARDINAL_INSTALL_DIR CARDINAL_FINAL_INSTALL_DIR CARDINAL_SOURCE_DIR)
  if(NOT ${_required})
    message(FATAL_ERROR "CardinalInstallApp.cmake: ${_required} is required")
  endif()
endforeach()
if(NOT EXISTS "${CARDINAL_APP}")
  message(FATAL_ERROR "CardinalInstallApp.cmake: '${CARDINAL_APP}' does not exist -- build it first")
endif()

find_program(_patchelf patchelf)
if(NOT _patchelf)
  message(FATAL_ERROR
    "CardinalInstallApp.cmake: 'patchelf' is required to produce a "
    "relocatable install (RPATH rewriting) but wasn't found on PATH")
endif()
find_program(_rsync rsync)
if(NOT _rsync)
  message(FATAL_ERROR "CardinalInstallApp.cmake: 'rsync' is required but wasn't found on PATH")
endif()

# Normalized (trailing-slash-free) forms used for prefix matching below.
get_filename_component(_stage_dir "${CARDINAL_STAGE_DIR}" ABSOLUTE)
get_filename_component(_staging_install_dir "${CARDINAL_INSTALL_DIR}" ABSOLUTE)
get_filename_component(_final_install_dir "${CARDINAL_FINAL_INSTALL_DIR}" ABSOLUTE)
set(_final_staged_dir "${_final_install_dir}/install")

file(MAKE_DIRECTORY "${_final_install_dir}/bin")
file(MAKE_DIRECTORY "${_final_install_dir}/lib")

# Computes the $ORIGIN-relative replacement for one old RPATH entry already
# known to be one of step 1's seven staged dependencies, now living under
# CARDINAL_FINAL_INSTALL_DIR/install instead of CARDINAL_INSTALL_DIR.
# Remapped individually, not collapsed into the flat MOOSE target below:
# collapsing broke cardinal-opt with "libocca.so: cannot open shared object
# file".
function(cardinal_install_relink_staged_entry entry_abs dest_dir out_var)
  file(RELATIVE_PATH _rel_to_staging "${_staging_install_dir}" "${entry_abs}")
  set(_new_target "${_final_staged_dir}/${_rel_to_staging}")
  file(RELATIVE_PATH _rel_from_dest "${dest_dir}" "${_new_target}")
  string(REGEX REPLACE "/$" "" _rel_from_dest "${_rel_from_dest}")
  if(_rel_from_dest STREQUAL "" OR _rel_from_dest STREQUAL ".")
    set(${out_var} "\$ORIGIN" PARENT_SCOPE)
  else()
    set(${out_var} "\$ORIGIN/${_rel_from_dest}" PARENT_SCOPE)
  endif()
endfunction()

# Rewrites patchelf's ":"-joined rpath list on the destination (already-
# copied) file, reading the source file's original rpath as input. Each old
# entry becomes one of:
#   - unchanged, if already $ORIGIN-relative or genuinely external;
#   - individually remapped under CARDINAL_FINAL_INSTALL_DIR/install, if one
#     of step 1's seven staged dependencies;
#   - collapsed to the single shared $ORIGIN<origin_suffix> target, if some
#     other CARDINAL_STAGE_DIR path (Cardinal's own output, or a MOOSE
#     framework/module library).
function(cardinal_install_relink source_for_rpath dest origin_suffix)
  execute_process(
    COMMAND "${_patchelf}" --print-rpath "${source_for_rpath}"
    OUTPUT_VARIABLE _old_rpath
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "CardinalInstallApp.cmake: 'patchelf --print-rpath ${source_for_rpath}' failed")
  endif()
  get_filename_component(_dest_dir "${dest}" DIRECTORY)
  set(_new_entries "")
  set(_added_flat_target FALSE)
  if(_old_rpath)
    string(REPLACE ":" ";" _old_rpath_list "${_old_rpath}")
    foreach(_entry IN LISTS _old_rpath_list)
      if(_entry MATCHES "^\\$ORIGIN")
        # Already self-relative -- not a real filesystem path
        # (get_filename_component(... ABSOLUTE) would mangle the literal
        # "$ORIGIN" token into a bogus path).
        list(APPEND _new_entries "${_entry}")
        continue()
      endif()
      get_filename_component(_entry_abs "${_entry}" ABSOLUTE)
      string(FIND "${_entry_abs}/" "${_staging_install_dir}/" _staged_pos)
      string(FIND "${_entry_abs}/" "${_stage_dir}/" _stage_pos)
      if(_staged_pos EQUAL 0)
        cardinal_install_relink_staged_entry("${_entry_abs}" "${_dest_dir}" _remapped)
        list(APPEND _new_entries "${_remapped}")
      elseif(_stage_pos EQUAL 0)
        if(NOT _added_flat_target)
          list(APPEND _new_entries "\$ORIGIN${origin_suffix}")
          set(_added_flat_target TRUE)
        endif()
      else()
        list(APPEND _new_entries "${_entry}")  # genuinely external
      endif()
    endforeach()
  endif()
  list(REMOVE_DUPLICATES _new_entries)
  list(JOIN _new_entries ":" _new_rpath)
  execute_process(
    COMMAND "${_patchelf}" --set-rpath "${_new_rpath}" "${dest}"
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "CardinalInstallApp.cmake: 'patchelf --set-rpath ... ${dest}' failed")
  endif()
endfunction()

# Mirrors CARDINAL_INSTALL_DIR's own layout exactly under
# CARDINAL_FINAL_INSTALL_DIR/install (structure-preserving, unlike
# cardinal_install_relink above, which flattens everything it copies into
# one directory). Each RPATH entry gets its own individually-computed
# $ORIGIN-relative replacement: collapsing to one shared value would point
# at the wrong place (nekRS's own install has two different build-tree
# rpath entries on the same binary, one for lib/ and a separate one for
# occa/lib/) and silently drop every entry after the first.
#
# An old entry under CARDINAL_STAGE_DIR but not CARDINAL_INSTALL_DIR itself
# (e.g. a from-source PETSc/libMesh/WASP lib) has no corresponding new
# location -- left as its original absolute path (not fully relocatable for
# it), with a warning so it's visible rather than silently wrong.
#
# Silently skips anything patchelf doesn't recognize as ELF (headers,
# scripts, *.cmake configs, docs, ...).
function(cardinal_install_relink_mirrored source dest)
  execute_process(
    COMMAND "${_patchelf}" --print-rpath "${source}"
    OUTPUT_VARIABLE _old_rpath
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    return()  # not an ELF file (or no dynamic section) -- nothing to do
  endif()
  if(NOT _old_rpath)
    return()  # no RPATH at all -- nothing to rewrite
  endif()

  get_filename_component(_dest_dir "${dest}" DIRECTORY)
  set(_new_entries "")
  string(REPLACE ":" ";" _old_rpath_list "${_old_rpath}")
  foreach(_entry IN LISTS _old_rpath_list)
    if(_entry MATCHES "^\\$ORIGIN")
      # Already self-relative (e.g. Embree's own CMake install already uses
      # $ORIGIN) -- not a real filesystem path to resolve.
      list(APPEND _new_entries "${_entry}")
      continue()
    endif()
    get_filename_component(_entry_abs "${_entry}" ABSOLUTE)
    string(FIND "${_entry_abs}/" "${_staging_install_dir}/" _staged_pos)
    string(FIND "${_entry_abs}/" "${_stage_dir}/" _stage_pos)
    if(_staged_pos EQUAL 0)
      cardinal_install_relink_staged_entry("${_entry_abs}" "${_dest_dir}" _remapped)
      list(APPEND _new_entries "${_remapped}")
    elseif(_stage_pos EQUAL 0)
      message(WARNING "CardinalInstallApp.cmake: ${source}: RPATH entry '${_entry}' is inside "
        "the build tree but outside the staged install (likely a from-source PETSc/libMesh/"
        "WASP) -- left as an absolute path; this install won't be relocatable for it.")
      list(APPEND _new_entries "${_entry}")
    else()
      list(APPEND _new_entries "${_entry}")  # genuinely external
    endif()
  endforeach()
  list(REMOVE_DUPLICATES _new_entries)
  list(JOIN _new_entries ":" _new_rpath)
  execute_process(
    COMMAND "${_patchelf}" --set-rpath "${_new_rpath}" "${dest}"
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "CardinalInstallApp.cmake: 'patchelf --set-rpath ... ${dest}' failed")
  endif()
endfunction()

# --- Step 1: nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/XDG/nuclear_data.
# -a preserves the symlink chains libtool-style shared libraries rely on
# (libfoo.so -> libfoo.so.1 -> libfoo.so.1.2.3).
if(NOT _staging_install_dir STREQUAL _final_staged_dir)
  file(MAKE_DIRECTORY "${_final_staged_dir}")
  execute_process(
    COMMAND "${_rsync}" -a "${_staging_install_dir}/" "${_final_staged_dir}/"
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "CardinalInstallApp.cmake: rsync of ${_staging_install_dir} to ${_final_staged_dir} failed")
  endif()

  # The whole tree, not just bin/ and lib/ -- nekRS's own install scatters ELF
  # content elsewhere too (occa/lib/, gslib/, nek5000/, tools/, ...); cheaper to
  # probe every file (most calls fail fast below) than to hand-enumerate locations.
  file(GLOB_RECURSE _copied_files LIST_DIRECTORIES false "${_final_staged_dir}/*")
  foreach(_dest IN LISTS _copied_files)
    if(IS_SYMLINK "${_dest}")
      continue()  # relink the real file; the symlink alongside it already points at it by name
    endif()
    file(RELATIVE_PATH _rel "${_final_staged_dir}" "${_dest}")
    set(_source "${_staging_install_dir}/${_rel}")
    if(EXISTS "${_source}")
      cardinal_install_relink_mirrored("${_source}" "${_dest}")
    endif()
  endforeach()
  message(STATUS "Cardinal: copied the staged nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/XDG/nuclear_data install from ${_staging_install_dir} to ${_final_staged_dir}")
endif()

# --- Step 2: the app itself, plus whatever MOOSE framework/module
# libraries it needs -- these have no install step of their own at all.

# The index: basename -> realpath, for every *.so* under Cardinal's own
# compiled output and contrib/moose.
file(GLOB_RECURSE _stage_so_files LIST_DIRECTORIES false
  "${_stage_dir}/lib/*.so*"
  "${_stage_dir}/test/lib/*.so*"
  "${_stage_dir}/contrib/moose/*.so*")
set(_index_names "")
set(_index_paths "")
foreach(_f IN LISTS _stage_so_files)
  get_filename_component(_f_name "${_f}" NAME)
  list(FIND _index_names "${_f_name}" _idx)
  if(_idx EQUAL -1)
    get_filename_component(_f_real "${_f}" REALPATH)
    list(APPEND _index_names "${_f_name}")
    list(APPEND _index_paths "${_f_real}")
  endif()
endforeach()

# Returns (in out_var) the library names `patchelf --print-needed` reports
# for `target` -- no path resolution, just the raw names.
function(cardinal_install_needed_names target out_var)
  execute_process(
    COMMAND "${_patchelf}" --print-needed "${target}"
    OUTPUT_VARIABLE _out
    RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "CardinalInstallApp.cmake: 'patchelf --print-needed ${target}' failed")
  endif()
  string(STRIP "${_out}" _out)
  string(REPLACE "\n" ";" _names "${_out}")
  list(REMOVE_ITEM _names "")
  set(${out_var} "${_names}" PARENT_SCOPE)
endfunction()

# BFS over the transitive closure of needed names, starting from the app:
# `patchelf --print-needed` only reports direct deps, so each newly-copied
# library's own needed names get pushed back onto the worklist too.
#
# Uses the index above, not `ldd`: `ldd` resolves each needed name through
# the object's actual RPATH, which breaks from the second install onward
# -- by then CARDINAL_APP's own RPATH already contains
# CARDINAL_INSTALL_DIR/lib ahead of the build-tree paths, holding stale
# copies from the first install, and `ldd` would resolve to those instead
# of the authoritative CARDINAL_STAGE_DIR originals.
cardinal_install_needed_names("${CARDINAL_APP}" _worklist)
set(_seen "")
set(_installed_libs "")
while(_worklist)
  list(POP_FRONT _worklist _needed_name)
  list(FIND _seen "${_needed_name}" _already)
  if(NOT _already EQUAL -1)
    continue()
  endif()
  list(APPEND _seen "${_needed_name}")

  list(FIND _index_names "${_needed_name}" _idx)
  if(_idx EQUAL -1)
    continue()  # not ours -- system/container lib, or one of step 1's dependencies
  endif()
  list(GET _index_paths ${_idx} _real)

  # Always (re-)copy and relink, even if a same-named file already exists from an
  # earlier install -- an install should always reflect the current build, same as
  # a plain `make install`; skipping would let it quietly go stale across
  # incremental rebuilds.
  get_filename_component(_real_name "${_real}" NAME)
  set(_dest "${_final_install_dir}/lib/${_real_name}")
  file(COPY_FILE "${_real}" "${_dest}")
  file(CHMOD "${_dest}" PERMISSIONS
    OWNER_READ OWNER_WRITE OWNER_EXECUTE
    GROUP_READ GROUP_EXECUTE
    WORLD_READ WORLD_EXECUTE)
  cardinal_install_relink("${_real}" "${_dest}" "")
  list(APPEND _installed_libs "${_real_name}")

  # The common libtool case: needed names and real file names differ (e.g.
  # libfoo.so.1 vs. libfoo.so.1.2.3); symlinked to match.
  if(NOT _needed_name STREQUAL _real_name)
    set(_link "${_final_install_dir}/lib/${_needed_name}")
    file(REMOVE "${_link}")
    file(CREATE_LINK "${_real_name}" "${_link}" SYMBOLIC)
  endif()

  cardinal_install_needed_names("${_real}" _more_needed)
  list(APPEND _worklist ${_more_needed})
endwhile()
list(REMOVE_DUPLICATES _installed_libs)

get_filename_component(_app_name "${CARDINAL_APP}" NAME)

# Reads the METHOD this build was configured for back off CARDINAL_APP's
# own name (cardinal-<method>) rather than taking it as a separate
# argument, so this script automatically tracks CMakeLists.txt's
# _cardinal_method. Used below for the module data-dir check, matching
# MOOSE's lib<module>-<method>.so naming.
if(_app_name MATCHES "^cardinal-(.+)$")
  set(_app_method "${CMAKE_MATCH_1}")
else()
  message(FATAL_ERROR "CardinalInstallApp.cmake: '${_app_name}' doesn't "
    "match cardinal-<method> -- can't determine which METHOD's module "
    "data directories (e.g. solid_mechanics/data) to install, and skipping "
    "them would silently produce a binary that mooseErrors on startup")
endif()

set(_app_dest "${_final_install_dir}/bin/${_app_name}")
file(COPY_FILE "${CARDINAL_APP}" "${_app_dest}")
file(CHMOD "${_app_dest}" PERMISSIONS
  OWNER_READ OWNER_WRITE OWNER_EXECUTE
  GROUP_READ GROUP_EXECUTE
  WORLD_READ WORLD_EXECUTE)
cardinal_install_relink("${CARDINAL_APP}" "${_app_dest}" "/../lib")

# Convenience symlink at the prefix root, alongside install/, matching
# where the native Makefile build puts the app. Safe wherever added:
# MOOSE's Moose::getExec() resolves the running executable's path via
# readlink("/proc/<pid>/exe"), which the kernel always resolves to the real
# file regardless of which symlink invoked it. Only added when
# CARDINAL_FINAL_INSTALL_DIR is the Cardinal checkout itself (e.g.
# --install-prefix $(pwd)); for an unrelated install prefix there's no
# checkout layout for it to match, so it'd just be clutter.
get_filename_component(_source_dir_abs "${CARDINAL_SOURCE_DIR}" ABSOLUTE)
if(_final_install_dir STREQUAL _source_dir_abs)
  set(_app_root_link "${_final_install_dir}/${_app_name}")
  file(REMOVE "${_app_root_link}")
  file(CREATE_LINK "bin/${_app_name}" "${_app_root_link}" SYMBOLIC)
endif()

# Which modules register a data dir varies by ENABLE_* configuration, so
# this checks every module library actually copied above
# (lib<module>-<app_method>.so) for a matching data/ dir alongside its
# source, rather than hardcoding a module list.
function(cardinal_install_data_dir name data_dir)
  if(IS_DIRECTORY "${data_dir}")
    file(MAKE_DIRECTORY "${_final_install_dir}/share/${name}")
    file(COPY "${data_dir}" DESTINATION "${_final_install_dir}/share/${name}")
    message(STATUS "Cardinal: installed '${name}' data files into ${_final_install_dir}/share/${name}/data")
  endif()
endfunction()

cardinal_install_data_dir(moose "${CARDINAL_STAGE_DIR}/contrib/moose/framework/data")
foreach(_lib_name IN LISTS _installed_libs)
  if(_lib_name MATCHES "^lib(.+)-${_app_method}\\.so")
    cardinal_install_data_dir("${CMAKE_MATCH_1}" "${CARDINAL_STAGE_DIR}/contrib/moose/modules/${CMAKE_MATCH_1}/data")
  endif()
endforeach()

list(LENGTH _installed_libs _n_libs)
message(STATUS
  "Cardinal: installed ${_app_name} into ${_final_install_dir}/bin, "
  "relinked against ${_n_libs} build-tree librar(y/ies) copied into "
  "${_final_install_dir}/lib (external dependencies left in place)")
