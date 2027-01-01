[Mesh]
  [sphere]
    type = FileMeshGenerator
    file = ../meshes/hex_cube.e
  []
  [solid1]
    type = SubdomainIDGenerator
    input = sphere
    subdomain_id = '100'
  []
  [sphereb]
    type = FileMeshGenerator
    file = ../meshes/hex_cube.e
  []
  [solid2]
    type = SubdomainIDGenerator
    input = sphereb
    subdomain_id = '200'
  []
  [spherec]
    type = FileMeshGenerator
    file = ../meshes/hex_cube.e
  []
  [solid3]
    type = SubdomainIDGenerator
    input = spherec
    subdomain_id = '300'
  []
  [combine]
    type = CombinerGenerator
    inputs = 'solid1 solid2 solid3'
    positions_file = pebble_centers.txt
  []

  allow_renumbering = false
[]

[Problem]
  type = OpenMCCellAverageProblem
  temperature_blocks = '100 200 300'
  initial_properties = xml
  verbose = true
  cell_level = 0

  power = 100.0

  [Tallies]
    [Mesh]
      type = MeshTally
      mesh_translations_file = pebble_centers.txt
      mesh_template = '../meshes/hex_cube.e'

      normalize_by_global_tally = false
    []
  []
[]

[Executioner]
  type = Steady
[]

[Postprocessors]
  [kappa_fission]
    type = ElementIntegralVariablePostprocessor
    variable = kappa_fission
  []
  [heat_pebble1]
    type = ElementIntegralVariablePostprocessor
    variable = kappa_fission
    block = '100'
  []
  [heat_pebble2]
    type = ElementIntegralVariablePostprocessor
    variable = kappa_fission
    block = '200'
  []
  [heat_pebble3]
    type = ElementIntegralVariablePostprocessor
    variable = kappa_fission
    block = '300'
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
  [pebble_2_pd_1]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 4.75'
  []
  [pebble_2_pd_2]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 3.25'
  []
  [pebble_3_pd_1]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 8.75'
  []
  [pebble_3_pd_2]
    type = PointValue
    variable = kappa_fission
    point = '0.0 0.0 7.25'
  []
[]

[Outputs]
  execute_on = final
  csv = true
  hide = 'temp  cell_instance cell_id'
[]
