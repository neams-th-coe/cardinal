#!/usr/bin/env python
#********************************************************************/
#*                  SOFTWARE COPYRIGHT NOTIFICATION                 */
#*                             Cardinal                             */
#*                                                                  */
#*                  (c) 2021 UChicago Argonne, LLC                  */
#*                        ALL RIGHTS RESERVED                       */
#*                                                                  */
#*                 Prepared by UChicago Argonne, LLC                */
#*               Under Contract No. DE-AC02-06CH11357               */
#*                With the U. S. Department of Energy               */
#*                                                                  */
#*             Prepared by Battelle Energy Alliance, LLC            */
#*               Under Contract No. DE-AC07-05ID14517               */
#*                With the U. S. Department of Energy               */
#*                                                                  */
#*                 See LICENSE for full restrictions                */
#********************************************************************/

import sys
import os
import subprocess

MOOSE_DIR = os.getenv('MOOSE_DIR', os.path.abspath(os.path.join(os.path.dirname(__name__), '..', 'contrib', 'moose')))
if not os.path.exists(MOOSE_DIR):
    MOOSE_DIR = os.path.abspath(os.path.join(os.path.dirname(__name__), '..', 'moose'))
if not os.path.exists(MOOSE_DIR):
    MOOSE_DIR = os.path.abspath(os.path.join(os.path.dirname(__name__), '..', '..', 'moose'))
if not os.path.exists(MOOSE_DIR):
    raise Exception('Failed to locate MOOSE, specify the MOOSE_DIR environment variable.')
os.environ['MOOSE_DIR'] = MOOSE_DIR

large_media = os.path.abspath(os.path.join(MOOSE_DIR, "large_media"))
if (not os.path.exists(large_media) or len(os.listdir(large_media)) == 0):
  raise Exception("To build Cardinal's documentation, MOOSE's large_media submodule must be checked out. Try the following first:\n\ncd cardinal/contrib/moose\ngit submodule update --init large_media")

MOOSE_PYTHON_DIR = os.path.join(MOOSE_DIR, 'python')
if MOOSE_PYTHON_DIR not in sys.path:
    sys.path.append(MOOSE_PYTHON_DIR)

from MooseDocs import main

# Defaults CARDINAL_EXECUTABLE_DIR to ROOT_DIR (the git checkout root, for
# the plain-Makefile build where cardinal-opt ends up alongside it). A
# CMake-superbuild build overrides this separately, since its executable
# lives in a separate out-of-source tree -- SQA/git-based extensions still
# need ROOT_DIR, not this, to find real history in.
os.environ.setdefault("CARDINAL_EXECUTABLE_DIR", os.environ["ROOT_DIR"])

if __name__ == '__main__':
    os.chdir("..")

    # Overrides Doxyfile's own relative OUTPUT_DIRECTORY, which otherwise
    # writes into the checkout itself -- wrong for a CMake-superbuild
    # build, whose build tree is a separate, disposable mirror. Pipes the
    # unmodified Doxyfile through `doxygen -` with one extra assignment
    # appended, rather than editing the checked-in file: doxygen's config
    # parser is a flat top-to-bottom pass where the last assignment to a
    # tag wins. Defaults back to the original relative path otherwise.
    with open("doc/content/doxygen/Doxyfile") as f:
        doxyfile = f.read()
    doxygen_output_dir = os.environ.setdefault(
        "CARDINAL_DOXYGEN_OUTPUT_DIR", "doc/content/doxygen"
    )
    doxyfile += "\nOUTPUT_DIRECTORY = {}\n".format(doxygen_output_dir)
    subprocess.run(["doxygen", "-"], input=doxyfile, text=True)

    os.chdir("doc")
    sys.exit(main.run())
