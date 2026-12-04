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
  [delete_solid3]
    type = BlockDeletionGenerator
    input = combine
    block = 300
  []

  allow_renumbering = false
  parallel_type = replicated
[]

[Problem]
  type = OpenMCCellAverageProblem
  temperature_blocks = '100 200'
  initial_properties = xml
  verbose = true
  cell_level = 0

  power = 100.0

  # If block restriction fails, local normalization will decrease the
  # power density of the tested element
  [Tallies]
    [Mesh]
      type = MeshTally
      block = '200'

      normalize_by_global_tally = false
    []
  []
[]

[Executioner]
  type = Steady
[]

[Postprocessors]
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
[]

[Outputs]
  execute_on = final
  csv = true
  hide = 'temp cell_instance cell_id'
[]
