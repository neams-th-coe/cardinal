# cmake -P script: installs Cardinal -- cardinal-<method> (CARDINAL_APP), the
# MOOSE framework/module libraries it links, and nekRS/OpenMC/MOAB/Embree/
# double-down/DAGMC/nuclear_data -- into CARDINAL_FINAL_INSTALL_DIR as a
# self-contained, relocatable install that keeps working after CARDINAL_STAGE_DIR
# (the build tree, which includes CARDINAL_INSTALL_DIR, the staging copy of those
# last six dependencies built up by the ordinary build) is deleted.
#
# Two steps, in order:
#
# 1. CARDINAL_INSTALL_DIR's staged tree (the six dependencies, already merged into
#    one shared prefix -- the same CONTRIB_INSTALL_DIR merge Makefile.cardinal
#    uses) is copied wholesale into CARDINAL_FINAL_INSTALL_DIR/install. Kept in its
#    own subdirectory rather than the final prefix's root because it's a merge of
#    six independent install trees (nekRS alone scatters LICENSE, examples/,
#    gslib/, modulefiles/, ... at its top level) that would otherwise bury
#    cardinal-opt in unrelated files. Every ELF file in the copy gets its RPATH
#    rewritten the same way as step 2, since these were built assuming they'd live
#    at CARDINAL_INSTALL_DIR specifically (e.g. MOAB's CMAKE_INSTALL_RPATH is set
#    to that exact absolute path) and would otherwise reach back into
#    CARDINAL_STAGE_DIR once copied elsewhere.
# 2. cardinal-opt and the MOOSE framework/module libraries it needs -- which have
#    no install step of their own -- go directly into CARDINAL_FINAL_INSTALL_DIR's
#    own bin/lib/share, not nested under install/ like step 1: MOOSE's own
#    installed-data-file lookup hardcodes an <exe-dir>/../share/<name>/data
#    convention that requires the app to sit directly under the real prefix.
#
# Why a plain copy isn't enough: cardinal-opt's own RUNPATH, and critically each
# MOOSE framework/module library's own RUNPATH (confirmed with readelf -d), is a
# list of absolute paths into CARDINAL_STAGE_DIR, alongside genuinely external ones
# (/opt/petsc/lib, ...). DT_RUNPATH is not transitive -- the loader only consults
# the RUNPATH of the object doing the lookup, not the top-level executable's --
# which is exactly why each library carries its own RUNPATH to its siblings. So
# copying without rewriting each file's own RUNPATH would reach back into the
# (deleted) build tree the moment the loader resolves a second-level dependency.
#
# Step 2's method: index every *.so* under Cardinal's own output plus contrib/moose
# (framework/modules, and PETSc/libMesh/WASP too if built from source), then walk
# each DT_NEEDED name via `patchelf --print-needed` (repeated on every newly-found
# library, for the full transitive closure) and copy+relink whatever matches; a
# name that doesn't match is a genuine system/container/module lib, or one of the
# six dependencies step 1 already handled.
#
# Deliberately not implemented via `ldd`, which resolves each NEEDED name through
# the object's actual RUNPATH: that breaks on the second install onward, because by
# then CARDINAL_APP's own RUNPATH already contains CARDINAL_INSTALL_DIR/lib (ahead
# of the build-tree paths), which after a first install already holds copies of
# these libraries -- `ldd` would resolve to that stale copy instead of the
# authoritative CARDINAL_STAGE_DIR original, silently poisoning every install after
# the first. A pre-built index sidesteps this by never asking the loader to
# resolve anything.
#
# Relinking in step 2 isn't a pure flatten into lib/, either: cardinal-opt's own
# RUNPATH carries a separate entry for CARDINAL_INSTALL_DIR/lib, which must be
# remapped differently from its MOOSE entries -- see cardinal_install_relink below
# for how the two are told apart.
#
# Expected -D arguments:
#   CARDINAL_APP               - path to the built cardinal-<method> executable
#   CARDINAL_STAGE_DIR         - the build tree root (CMAKE_BINARY_DIR)
#   CARDINAL_INSTALL_DIR       - nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/
#                                 nuclear_data's fixed staging location (always
#                                 CARDINAL_STAGE_DIR/install)
#   CARDINAL_FINAL_INSTALL_DIR - the real, user-facing install prefix
#                                 (CMAKE_INSTALL_PREFIX): the app's own bin/lib/share
#                                 go directly here, staged dependencies under
#                                 this/install
#   CARDINAL_SOURCE_DIR        - the Cardinal checkout CMake was configured from
#                                 (CMAKE_SOURCE_DIR); only used to decide whether to
#                                 add the cardinal-opt root symlink below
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
# Where step 1 (below) lands -- deliberately CARDINAL_FINAL_INSTALL_DIR's
# own install/ subdirectory, not its root; see the file header.
set(_final_staged_dir "${_final_install_dir}/install")

file(MAKE_DIRECTORY "${_final_install_dir}/bin")
file(MAKE_DIRECTORY "${_final_install_dir}/lib")

# Computes the $ORIGIN-relative replacement for one old RPATH entry already known
# to be under CARDINAL_INSTALL_DIR -- one of step 1's six staged dependencies, now
# living under CARDINAL_FINAL_INSTALL_DIR/install instead. Shared by both relink
# functions below: cardinal-opt needs this too, not just its own MOOSE libraries --
# its RUNPATH carries a separate entry for CARDINAL_INSTALL_DIR/lib, which must be
# remapped here rather than collapsed into the flat MOOSE target (doing so broke
# cardinal-opt with "libocca.so: cannot open shared object file").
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

# Rewrites patchelf's ":"-joined rpath list. Applied to the destination
# (already-copied) file, using the source file's original rpath as input (before
# it was moved, so the build-tree-vs-external distinction is unambiguous). Each old
# entry becomes one of:
#   - unchanged, if already $ORIGIN-relative or genuinely external;
#   - individually remapped under CARDINAL_FINAL_INSTALL_DIR/install, if it was one
#     of step 1's six staged dependencies (see cardinal_install_relink_staged_entry
#     above);
#   - collapsed to the single shared $ORIGIN<origin_suffix> target, if it was some
#     other CARDINAL_STAGE_DIR path (Cardinal's own output, or a MOOSE
#     framework/module library) -- the one genuinely flattening step, correct here
#     since the caller already knows dest was copied into that same flat target.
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
        # Already self-relative -- not a real filesystem path to resolve
        # (get_filename_component(... ABSOLUTE) would mangle the literal "$ORIGIN"
        # token into a bogus path).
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

# For the bulk staging-tree copy below: this is a structure-preserving mirror --
# rsync -a reproduces CARDINAL_INSTALL_DIR's own layout exactly under
# CARDINAL_FINAL_INSTALL_DIR/install -- unlike cardinal_install_relink above, which
# additionally flattens whatever it copies that isn't one of the six staged
# dependencies (Cardinal's own output, MOOSE framework/module libraries) into one
# destination directory. Every entry this function touches instead gets its own,
# individually-computed $ORIGIN-relative replacement (via
# cardinal_install_relink_staged_entry above), not one shared value: collapsing
# would point at the wrong place (nekRS's own install has two different build-tree
# rpath entries on the same binary, one for lib/ and a separate one for occa/lib/,
# not interchangeable) and silently drop every entry after the first.
#
# An old entry under CARDINAL_STAGE_DIR but not under CARDINAL_INSTALL_DIR
# specifically (e.g. a from-source PETSc/libMesh/WASP lib under contrib/moose,
# which this copy doesn't touch) has no corresponding new location -- left as its
# original absolute path (a real, narrower limitation: that dependency combination
# isn't fully relocatable yet), with a warning so it's visible rather than silently
# wrong.
#
# Also silently skips anything patchelf doesn't recognize as ELF (most files in a
# large third-party install -- headers, scripts, *.cmake configs, docs, ...).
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
      # $ORIGIN) -- not a real filesystem path to resolve
      # (get_filename_component(... ABSOLUTE) would mangle the literal "$ORIGIN"
      # token into a bogus path that could wrongly look like it's in the build tree).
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

# --- Step 1: bring the staged nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/
# nuclear_data tree along to the real install prefix, unless it's already
# there. -a preserves the symlink chains libtool-style shared libraries
# rely on (libfoo.so -> libfoo.so.1 -> libfoo.so.1.2.3).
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
  message(STATUS "Cardinal: copied the staged nekRS/OpenMC/MOAB/Embree/double-down/DAGMC/nuclear_data install from ${_staging_install_dir} to ${_final_staged_dir}")
endif()

# --- Step 2: the app itself, plus whatever MOOSE framework/module
# libraries it needs -- these have no install step of their own at all.

# The index: basename -> realpath, for every *.so* under Cardinal's own
# compiled output and contrib/moose (see rationale above). First match
# wins on a basename collision (not expected in practice).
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

# Returns (in out_var) the literal DT_NEEDED strings of `target` -- no
# path resolution at all, just the raw list `patchelf` reads out of the
# ELF dynamic section.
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

# BFS over the transitive closure of DT_NEEDED names, starting from the app:
# `patchelf --print-needed` only reports direct deps, so each newly-copied
# library's own needed names get pushed back onto the worklist too (replicating
# what `ldd` gives for free, but through the index above, not path resolution).
cardinal_install_needed_names("${CARDINAL_APP}" _worklist)
set(_seen "")            # NEEDED names already processed (skip repeats)
set(_installed_libs "")  # install/lib basenames copied so far, for the summary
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

  # Recreate the DT_NEEDED-visible name as a symlink alongside it when it
  # differs from the real file's own basename (the common libtool case:
  # DT_NEEDED carries the SONAME, e.g. libfoo.so.1, symlinked to the fully
  # versioned real file, e.g. libfoo.so.1.2.3).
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

# The METHOD this build was configured for (opt, dbg, devel, prof, oprof, ...) is
# read back off CARDINAL_APP's own name (cardinal-<method>) rather than passed in
# separately, so this script automatically tracks CMakeLists.txt's
# _cardinal_method. Used below for the module data-dir check, matching MOOSE's
# lib<module>-<method>.so naming.
#
# FATAL_ERROR, not a warning, if this can't be determined: Registry::
# determineDataFilePath (framework/src/base/Registry.C) mooseErrors the moment a
# registered data path can't be found, via a static initializer that runs before
# main() -- so a missing data dir isn't a degraded install, it's a binary that
# refuses to start at all while `cardinal-install` reports success. (Confirmed
# directly: a missing framework data dir made cardinal-opt mooseError on startup.)
# solid_mechanics (SolidMechanicsApp.C) registers one and is always linked today.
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

# Convenience symlink at the prefix root, alongside install/ -- so the app is
# reachable as CARDINAL_FINAL_INSTALL_DIR/cardinal-opt too, matching where the
# native Makefile build puts it. Safe wherever added: MOOSE's Moose::getExec()
# resolves the running executable's path via readlink("/proc/<pid>/exe"), which the
# kernel always resolves to the real file regardless of which symlink was used to
# invoke it -- so running through this symlink still finds
# CARDINAL_FINAL_INSTALL_DIR/share/<name>/data correctly. Only added when
# CARDINAL_FINAL_INSTALL_DIR is the Cardinal checkout itself (e.g.
# --install-prefix $(pwd), see with_cmake.md); for an unrelated install prefix
# there's no checkout layout for it to match, so it'd just be clutter.
get_filename_component(_source_dir_abs "${CARDINAL_SOURCE_DIR}" ABSOLUTE)
if(_final_install_dir STREQUAL _source_dir_abs)
  set(_app_root_link "${_final_install_dir}/${_app_name}")
  file(REMOVE "${_app_root_link}")
  file(CREATE_LINK "bin/${_app_name}" "${_app_root_link}" SYMBOLIC)
endif()

# Runtime library loading isn't the only thing "whatever it needs to run" covers --
# MOOSE's Registry::determineDataFilePath (framework/src/base/Registry.C) looks for
# each registered app/module's "data" directory at a documented convention:
#   <exe-dir>/../share/<name>/data   (installed)
#   <in-tree path relative to the registering *App.C>   (fallback)
# Without either, cardinal-opt mooseErrors on startup (confirmed directly, once
# CARDINAL_STAGE_DIR was moved out of the way). Every registering module needs its
# own literally-named "data" directory alongside its source, so rather than
# hardcode which linked modules register one, just check the framework's own
# (always needed) plus, for every module library actually copied above, whether it
# has a matching data/ dir (module directory name == registered name in every case
# observed) -- a plain filesystem check that stays correct regardless of which
# modules a given ENABLE_* configuration links in.
#
# The METHOD-matching regex below uses _app_method (read off CARDINAL_APP's name
# above), not a hardcoded opt/dbg alternation, since MOOSE module libraries are
# named lib<module>-<method>.so for every METHOD.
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
