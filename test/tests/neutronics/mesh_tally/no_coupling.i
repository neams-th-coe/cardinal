[Mesh]
  [sphere]
    type = FileMeshGenerator
    file = ../meshes/hex_cube.e
  []

  allow_renumbering = false
[]

[Problem]
  type = OpenMCCellAverageProblem
  verbose = true
  power = 100.0

  [Tallies]
    [Mesh]
      type = MeshTally
      check_tally_sum = false
    []
  []
[]

[Executioner]
  type = Steady
[]

[Postprocessors]
  [power]
    type = ElementIntegralVariablePostprocessor
    variable = kappa_fission
  []
  [pebble_1_pd_1]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 0.75'
  []
  [pebble_1_pd_2]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 -0.75'
  []
[]

[Outputs]
  csv = true
  execute_on = final
[]
