# Optional environment variables:
#
# To control where various third-party dependencies are.
# NOTE: If you change any of these partway through a build, you will need to
# clear out the build/ and install/ directories to be sure the proper build
# flags are used, with "rm -rf build/ install/"

# * CONTRIB_DIR      : Dir with third-party dependencies (default: contrib)
# * MOOSE_DIR        : Top-level MOOSE dir (default: $(CONTRIB_DIR)/moose)
# * NEKRS_DIR        : Top-level NekRS dir (default: $(CONTRIB_DIR)/nekRS)
# * OPENMC_DIR       : Top-level OpenMC dir (default: $(CONTRIB_DIR)/openmc)
# * DAGMC_DIR        : Top-level DagMC dir (default: $(CONTRIB_DIR)/DAGMC)
# * EMBREE_DIR       : Top-level Embree dir (default: $(CONTRIB_DIR)/embree)
# * DOUBLEDOWN_DIR   : Top-level Double-Down dir (default: $(CONTRIB_DIR)/double-down)
# * MOAB_DIR         : Top-level Moab dir (default: $(CONTRIB_DIR)/moab)
# * GRIFFIN_DIR      : Top-level Griffin dir (default: $(CONTRIB_DIR)/griffin)
# * TMAP8_DIR        : Top-level TMAP8 dir (default: $(CONTRIB_DIR)/tmap8)
# * BISON_DIR        : Top-level Bison dir (default: $(CONTRIB_DIR)/bison)
# * SAM_DIR          : Top-level SAM dir (default: $(CONTRIB_DIR)/SAM)
# * SOCKEYE_DIR      : Top-level Sockeye dir (default: $(CONTRIB_DIR)/sockeye)
# * SODIUM_DIR       : Top-level sodium dir (default: $(CONTRIB_DIR)/sodium)
# * POTASSIUM_DIR    : Top-level potassium dir (default: $(CONTRIB_DIR)/potassium)
# * IAPWS95_DIR      : Top-level iapws95 dir (default: $(CONTRIB_DIR)/iapws95)

# * EIGEN3_DIR       : Top-level eigen3 dir (should contain FindEigen3.cmake). This
#                      is only needed if enabling DagMC.

# To control where OpenMC grabs HDF5 from; you don't need to set any of these unless
# you don't want to use the HDF5 that comes with PETSc

# * HDF5_ROOT         : Top-level HDF5 directory (default: $(PETSC_DIR)/$(PETSC_ARCH), meaning that
#                       the default is to use HDF5 downloaded by PETSc). This makefile
#                       will then get the header files from $(HDF5_ROOT)/include and the
#                       libraries from $(HDF5_ROOT)/lib.
# * HDF5_INCLUDE_DIR  : Top-level HDF5 header dir (default: $(HDF5_ROOT)/include)
# * HDF5_LIBDIR       : Top-level HDF5 lib dir (default: $(HDF5_ROOT)/lib)
# * PETSC_DIR         : Top-level PETSc dir (default: $(MOOSE_DIR)/petsc)
# * PETSC_ARCH        : PETSc architecture (default: arch-moose)
# ======================================================================================

# Whether you want to build with NekRS
ENABLE_NEK          ?= yes

# Whether you want to build with OpenMC
ENABLE_OPENMC       ?= yes

# Whether you want to build OpenMC with DAGMC support
ENABLE_DAGMC        ?= no

# Whether we want to use the double-precision interface to Embree for DAGMC
# ray tracing instead of MOAB.
ENABLE_DOUBLE_DOWN  ?= off

# If we want to build with XDG support or not.
ENABLE_XDG          ?= off

# What GPU backends to enable for Nek (if any)
OCCA_CUDA_ENABLED=0
OCCA_HIP_ENABLED=0
OCCA_OPENCL_ENABLED=0
OCCA_DPCPP_ENABLED=0

# Whether to enable AMGX in Nek (only available for Nvidia GPU)
AMGX_ENABLED=0

# If user forgot to set OCCA_CUDA_ENABLED for AMGX, turn it on for them
ifeq ($(AMGX_ENABLED),1)
  ifeq ($(OCCA_CUDA_ENABLED),0)
    $(info Turning on CUDA backend because AMGX was requested)
    OCCA_CUDA_ENABLED=1
  endif
endif

CARDINAL_DIR        := $(abspath $(dir $(word $(words $(MAKEFILE_LIST)),$(MAKEFILE_LIST))))
CONTRIB_DIR         := $(CARDINAL_DIR)/contrib
MOOSE_DIR           ?= $(CONTRIB_DIR)/moose

PETSC_DIR           ?= $(MOOSE_DIR)/petsc
PETSC_ARCH          ?= arch-moose
LIBMESH_DIR         ?= $(MOOSE_DIR)/libmesh/installed
CONTRIB_INSTALL_DIR ?= $(CARDINAL_DIR)/install

# Check that NEKRS_HOME is set to the correct location
ifeq ($(ENABLE_NEK), yes)
  include $(CARDINAL_DIR)/config/check_nekrs.mk
endif

# This is the Eigen3 location on CIVET. If you are using MOOSE's conda environment,
# you don't need to set these variables, because conda sets them for you. The only
# scenario where you might need to manually set these is if you're not using the
# conda environment. You will get a compile error about FindEigen3.cmake if you
# do indeed need to set these.
EIGEN3_DIR          ?= $(LIBMESH_DIR)/include
Eigen3_DIR          ?= $(EIGEN3_DIR)

# If HDF5_ROOT is set, use those settings to link HDF5 to OpenMC.
# Otherwise, use where PETSc will put HDF5 if downloading it.
ifeq ($(HDF5_ROOT),)
  HDF5_ROOT          := $(PETSC_DIR)/$(PETSC_ARCH)
  export HDF5_ROOT
endif

HDF5_INCLUDE_DIR    ?= $(HDF5_ROOT)/include
HDF5_LIBDIR         ?= $(HDF5_ROOT)/lib

ALL_MODULES         := no

# you may opt to enable additional modules by listing them here; any modules required
# by third-party dependencies will be re-enabled if necessary
FLUID_PROPERTIES    := yes
HEAT_TRANSFER       := yes
NAVIER_STOKES       := yes
RAY_TRACING         := yes
REACTOR             := yes
SOLID_MECHANICS     := yes
SOLID_PROPERTIES    := yes
STOCHASTIC_TOOLS    := yes
SUBCHANNEL          := yes
THERMAL_HYDRAULICS  := yes

# Configure the optional dependencies (NekRS, OpenMC, submodules, etc.)
include $(CARDINAL_DIR)/config/check_deps.mk

# Report what MOOSE modules are being used
include $(CARDINAL_DIR)/config/check_modules.mk

# BUILD_TYPE will be passed to CMake via CMAKE_BUILD_TYPE
ifeq ($(METHOD),dbg)
	BUILD_TYPE := Debug
else
	BUILD_TYPE := Release
endif

# need special flag when using MOOSE's conda environment for OpenMC's dependencies
ifeq ($(wildcard $(CONDA_PREFIX)/share/moose-compilers),)
    USE_OPENMC_VENDORED_LIBS := ON
else
    USE_OPENMC_VENDORED_LIBS := OFF
endif

XDG_BUILDDIR := $(CARDINAL_DIR)/build/xdg
XDG_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)

DAGMC_BUILDDIR := $(CARDINAL_DIR)/build/DAGMC
DAGMC_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)
DAGMC_INCLUDES := -I$(DAGMC_INSTALL_DIR)/include/dagmc

DOUBLEDOWN_BUILDDIR := $(CARDINAL_DIR)/build/double-down
DOUBLEDOWN_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)

EMBREE_BUILDDIR := $(CARDINAL_DIR)/build/embree
EMBREE_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)

MOAB_BUILDDIR := $(CARDINAL_DIR)/build/moab
MOAB_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)

NEKRS_BUILDDIR := $(CARDINAL_DIR)/build/nekrs
NEKRS_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)
NEKRS_INCLUDES := \
	-I$(NEKRS_DIR)/src \
	-I$(NEKRS_DIR)/src/app \
	-I$(NEKRS_DIR)/src/app/nrs \
	-I$(NEKRS_DIR)/src/app/nrs/bdry \
	-I$(NEKRS_DIR)/src/app/nrs/kernels \
	-I$(NEKRS_DIR)/src/app/nrs/plugins \
	-I$(NEKRS_DIR)/src/app/nrs/plugins/kernels \
	-I$(NEKRS_DIR)/src/app/nrs/postProcessing \
	-I$(NEKRS_DIR)/src/app/nrs/postProcessing/kernels \
	-I$(NEKRS_DIR)/src/bin \
	-I$(NEKRS_DIR)/src/core \
	-I$(NEKRS_DIR)/src/core/advsub \
	-I$(NEKRS_DIR)/src/core/bdry \
	-I$(NEKRS_DIR)/src/core/elliptic \
	-I$(NEKRS_DIR)/src/core/elliptic/axHelm \
	-I$(NEKRS_DIR)/src/core/elliptic/kernels \
	-I$(NEKRS_DIR)/src/core/elliptic/MG \
	-I$(NEKRS_DIR)/src/core/elliptic/MG/fdm \
	-I$(NEKRS_DIR)/src/core/elliptic/MG/fdm/kernels \
	-I$(NEKRS_DIR)/src/core/iofld \
	-I$(NEKRS_DIR)/src/core/kernels \
	-I$(NEKRS_DIR)/src/core/linearSolver \
	-I$(NEKRS_DIR)/src/core/linearSolver/amgx \
	-I$(NEKRS_DIR)/src/core/linearSolver/hypre \
	-I$(NEKRS_DIR)/src/core/linearSolver/kernels \
	-I$(NEKRS_DIR)/src/core/mesh \
	-I$(NEKRS_DIR)/src/core/mesh/kernels \
	-I$(NEKRS_DIR)/src/core/nekInterface \
	-I$(NEKRS_DIR)/src/core/neknek \
	-I$(NEKRS_DIR)/src/core/neknek/kernels \
	-I$(NEKRS_DIR)/src/core/plugins \
	-I$(NEKRS_DIR)/src/core/plugins/kernels \
	-I$(NEKRS_DIR)/src/core/pointInterpolation \
	-I$(NEKRS_DIR)/src/core/pointInterpolation/findpts \
	-I$(NEKRS_DIR)/src/core/pointInterpolation/findpts/kernels \
	-I$(NEKRS_DIR)/src/core/udf \
	-I$(NEKRS_DIR)/src/lib \
	-I$(NEKRS_DIR)/src/platform \
	-I$(NEKRS_DIR)/src/platform/linAlg \
	-I$(NEKRS_DIR)/src/platform/linAlg/kernels \
	-I$(NEKRS_DIR)/src/platform/ogs \
	-I$(NEKRS_DIR)/src/platform/ogs/kernels \
	-I$(NEKRS_DIR)/src/platform/par \
	-I$(NEKRS_DIR)/src/platform/utils \
	-I$(NEKRS_DIR)/src/solver \
	-I$(NEKRS_DIR)/src/solver/fluid \
	-I$(NEKRS_DIR)/src/solver/fluid/kernels \
	-I$(NEKRS_DIR)/src/solver/geom \
	-I$(NEKRS_DIR)/src/solver/geom/kernels \
	-I$(NEKRS_DIR)/src/solver/scalar \
	-I$(NEKRS_DIR)/src/solver/scalar/cvode \
	-I$(NEKRS_DIR)/src/solver/scalar/cvode/kernels \
	-I$(NEKRS_DIR)/src/solver/scalar/kernels \
	-I$(NEKRS_INSTALL_DIR)/gatherScatter \
	-I$(NEKRS_INSTALL_DIR)/include \
	-I$(NEKRS_INSTALL_DIR)/libparanumal/include \
	-I$(NEKRS_INSTALL_DIR)/include/core \
	-I$(NEKRS_INSTALL_DIR)/include/libP/parAlmond \
	-I$(NEKRS_INSTALL_DIR)/include/linAlg
NEKRS_LIBDIR := $(NEKRS_INSTALL_DIR)/lib
NEKRS_LIB := $(NEKRS_LIBDIR)/libnekrs.so
# This needs to be exported
export NEKRS_HOME=$(CARDINAL_DIR)

OPENMC_BUILDDIR := $(CARDINAL_DIR)/build/openmc
OPENMC_INSTALL_DIR := $(CONTRIB_INSTALL_DIR)
OPENMC_INCLUDES := -I$(OPENMC_INSTALL_DIR)/include
OPENMC_LIBDIR := $(OPENMC_INSTALL_DIR)/lib
OPENMC_LIB := $(OPENMC_LIBDIR)/libopenmc.so

ADDITIONAL_INCLUDES += -I$(CONTRIB_DIR)/nuclear_data

# This is used in $(FRAMEWORK_DIR)/build.mk
HDF5_INCLUDES       := -I$(HDF5_INCLUDE_DIR) -I$(HDF5_ROOT)/include

# ======================================================================================
# PETSc
# ======================================================================================

# Use compiler info discovered by PETSC
ifeq ($(PETSC_ARCH),)
	include $(PETSC_DIR)/$(PETSC_ARCH)/lib/petsc/conf/petscvariables
else
	include $(PETSC_DIR)/lib/petsc/conf/petscvariables
endif

# ======================================================================================
# MOOSE core objects
# ======================================================================================

FRAMEWORK_DIR      := $(MOOSE_DIR)/framework
include $(FRAMEWORK_DIR)/build.mk
include $(FRAMEWORK_DIR)/moose.mk

# ======================================================================================
# MOOSE modules
# ======================================================================================

include $(MOOSE_DIR)/modules/modules.mk

# ======================================================================================
# Third-Party Dependencies
# ======================================================================================

include $(CARDINAL_DIR)/config/add_flags.mk

# ======================================================================================
# External apps
# ======================================================================================

# libmesh_CXX, etc, were defined in build.mk
export CXX := $(libmesh_CXX)
export CC  := $(libmesh_CC)
export FC  := $(libmesh_F90)
export FFLAGS := $(libmesh_FFLAGS)
export CFLAGS := $(filter-out -DCOVERAGE_ENABLED -fprofile-arcs -ftest-coverage,$(libmesh_CFLAGS))
export CXXFLAGS := $(filter-out -DCOVERAGE_ENABLED -fprofile-arcs -ftest-coverage,$(libmesh_CXXFLAGS))
export CPPFLAGS := $(libmesh_CPPFLAGS)
export LDFLAGS := $(libmesh_LDFLAGS)
export LIBS := $(libmesh_LIBS)

export CARDINAL_DIR

APPLICATION_DIR    := $(CARDINAL_DIR)
APPLICATION_NAME   := cardinal

# Skipped when included from unit/Makefile (which sets CARDINAL_UNIT_INCLUDE
# before including this file): that file wants this same "cardinal"
# app.mk inclusion below too (for cardinal's own library, which
# cardinal-unit links against), just without actually building cardinal's
# own executable -- app.mk decides that from BUILD_EXEC alone (unset here
# means "library only"), so only these four variables need guarding, not
# APPLICATION_NAME or the include itself. Not a recursive $(MAKE), so none
# of app.mk's own STACK-based save/restore or any cross-process concern
# applies here.
ifndef CARDINAL_UNIT_INCLUDE
BUILD_EXEC         := yes
GEN_REVISION       := yes
DEP_APPS           := $(shell $(FRAMEWORK_DIR)/scripts/find_dep_apps.py $(APPLICATION_NAME))
INSTALLABLE_DIRS   := test/tests->tests tutorials
endif

ifeq ($(ENABLE_XDG), yes)
	ENABLE_XDG := ON
	include        $(CARDINAL_DIR)/config/embree.mk
	include        $(CARDINAL_DIR)/config/xdg.mk
else

ENABLE_XDG := OFF

build_xdg:
	$(info Skipping XDG build because ENABLE_XDG is not set to 'yes')

endif

ifeq ($(ENABLE_DAGMC), yes)
  ENABLE_DAGMC     := ON
  include          $(CARDINAL_DIR)/config/moab.mk
	ifeq ($(ENABLE_DOUBLE_DOWN), yes)
		ENABLE_DOUBLE_DOWN := ON

		ifneq ($(ENABLE_XDG), ON)
			include        $(CARDINAL_DIR)/config/embree.mk
		endif

		include        $(CARDINAL_DIR)/config/double_down.mk
	else
		ENABLE_DOUBLE_DOWN := OFF
	endif
  include          $(CARDINAL_DIR)/config/dagmc.mk
else

  build_dagmc:
  	$(info Skipping DagMC build because ENABLE_DAGMC is not set to 'yes')

  build_doubledown:
  	$(info Skipping Double-Down build because ENABLE_DAGMC is not set to 'yes')

  ifneq ($(ENABLE_XDG), ON)
    build_embree:
    	$(info Skipping Embree build because ENABLE_DOUBLE_DOWN or ENABLE_XDG are not set to 'yes')
  endif

  build_moab:
  	$(info Skipping MOAB build because ENABLE_DAGMC is not set to 'yes')

endif

ifeq ($(ENABLE_DOUBLE_DOWN), OFF)
  build_doubledown: build_moab
  	$(info Skipping Double-Down build because ENABLE_DOUBLE_DOWN is not set to 'yes')

  ifneq ($(ENABLE_XDG), ON)
    build_embree:
    	$(info Skipping Embree build because ENABLE_DOUBLE_DOWN or ENABLE_XDG are not set to 'yes')
	endif
endif

# autoconf-archive puts some arguments (e.g. -std=c++17) into the compiler
# variable rather than the compiler flags variable.
#
# cmake allows this, but wants any compiler arguments to be
# semicolon-separated, not space-separated
space := $(subst ,, )
LIBMESH_CC_LIST := $(subst $(space),;,$(libmesh_CC))
LIBMESH_CXX_LIST := $(subst $(space),;,$(libmesh_CXX))
LIBMESH_F90_LIST := $(subst $(space),;,$(libmesh_F90))

ifeq ($(ENABLE_NEK), yes)
  include            $(CARDINAL_DIR)/config/nekrs.mk
else

build_nekrs:
	$(info Skipping Nek build because ENABLE_NEK is not set to 'yes')

endif

ifeq ($(ENABLE_OPENMC), yes)
  include            $(CARDINAL_DIR)/config/openmc.mk
	ENABLE_OPENMC := ON
else

build_openmc:
	$(info Skipping OpenMC build because ENABLE_OPENMC is not set to 'yes')

endif

# ======================================================================================
# Building app objects defined in app.mk
# ======================================================================================

# ADDITIONAL_LIBS are used for linking in app.mk
# CC_LINKER_SLFLAG is from petscvariables
ADDITIONAL_LIBS := -L$(CARDINAL_DIR)/lib $(CC_LINKER_SLFLAG)$(CARDINAL_DIR)/lib

ifeq ($(ENABLE_NEK), yes)
  ADDITIONAL_LIBS += -L$(NEKRS_LIBDIR) -lnekrs -locca $(CC_LINKER_SLFLAG)$(NEKRS_LIBDIR)
endif

ifeq ($(ENABLE_OPENMC), ON)
  ADDITIONAL_LIBS += -L$(OPENMC_LIBDIR) -lopenmc -lhdf5_hl

	ifeq ($(ENABLE_XDG), ON)
		ADDITIONAL_LIBS += -lembree4 -lxdg
	endif

  ifeq ($(ENABLE_DAGMC), ON)
    ADDITIONAL_LIBS += -ldagmc -lMOAB
		ifeq ($(ENABLE_DOUBLE_DOWN), ON)
			ADDITIONAL_LIBS += -ldd

			ifneq ($(ENABLE_XDG), ON)
				ADDITIONAL_LIBS += -lembree4
			endif
		endif
  endif
  ADDITIONAL_LIBS += $(CC_LINKER_SLFLAG)$(OPENMC_LIBDIR)
endif

# Determine if we need libpng and where using pkg-config (if available)
LIBPNG_FLAGS ?= $(shell pkg-config --libs libpng 2>/dev/null)
ifneq (,$(findstring -lpng, $(LIBPNG_FLAGS)))
  ADDITIONAL_LIBS += $(LIBPNG_FLAGS)
  $(info Linking libpng: $(LIBPNG_FLAGS))
endif

include            $(FRAMEWORK_DIR)/app.mk

# app_objects are defined in moose.mk and built according to the rules in build.mk
# We need to build these first so we get include dirs. Order-only (the '|'): these
# are .PHONY guard targets with no file of their own, so as normal prerequisites they
# would make every app/test object perpetually "out of date" (a .PHONY prerequisite
# is never considered up to date), forcing a full rebuild on every invocation of make
# regardless of whether anything actually changed. Order-only prerequisites still
# guarantee these run first, without that side effect; genuine staleness from an
# actual header/library change is already tracked separately, per file, via the
# compiler-generated .d dependency files included above.
$(app_objects): | build_nekrs build_moab build_embree build_doubledown build_dagmc build_xdg build_openmc
$(test_objects): | build_nekrs build_moab build_embree build_doubledown build_dagmc build_xdg build_openmc

CARDINAL_EXTERNAL_FLAGS := \
	-L$(CARDINAL_DIR)/lib \
	$(CC_LINKER_SLFLAG)$(CARDINAL_DIR)/lib \
	$(BLASLAPACK_LIB) \
	$(PETSC_EXTERNAL_LIB_BASIC)

ifeq ($(ENABLE_NEK), yes)
  CARDINAL_EXTERNAL_FLAGS += -L$(NEKRS_LIBDIR) -lnekrs $(CC_LINKER_SLFLAG)$(NEKRS_LIBDIR)
endif

ifeq ($(ENABLE_OPENMC), ON)
  CARDINAL_EXTERNAL_FLAGS += -L$(OPENMC_LIBDIR) -L$(HDF5_LIBDIR) -lopenmc

	ifeq ($(ENABLE_XDG), ON)
		CARDINAL_EXTERNAL_FLAGS += -lembree4 -lxdg
	endif

  ifeq ($(ENABLE_DAGMC), ON)
    CARDINAL_EXTERNAL_FLAGS += -ldagmc -lMOAB
		ifeq ($(ENABLE_DOUBLE_DOWN), ON)
			CARDINAL_EXTERNAL_FLAGS += -ldd
			ifneq ($(ENABLE_XDG), ON)
			  CARDINAL_EXTERNAL_FLAGS += -lembree4
		  endif
		endif
  endif
  CARDINAL_EXTERNAL_FLAGS += $(CC_LINKER_SLFLAG)$(OPENMC_LIBDIR) \
	                           $(CC_LINKER_SLFLAG)$(HDF5_LIBDIR)
endif

# EXTERNAL_FLAGS are for rules in app.mk
$(app_LIB): EXTERNAL_FLAGS := $(CARDINAL_EXTERNAL_FLAGS)
$(app_test_LIB): EXTERNAL_FLAGS := $(CARDINAL_EXTERNAL_FLAGS)
$(app_EXEC): EXTERNAL_FLAGS := $(CARDINAL_EXTERNAL_FLAGS)
