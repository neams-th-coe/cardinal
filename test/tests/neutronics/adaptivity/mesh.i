[Mesh]
  [cube]
    type = FileMeshGenerator
    file = ../meshes/hex_cube.e
  []

  allow_renumbering = false
[]

[Adaptivity]
  steps = 1
  marker = uniform

  [Markers/uniform]
    type = UniformMarker
    mark = refine
  []
[]

[Problem]
  type = OpenMCCellAverageProblem
  verbose = true
  power = 1e4
  initial_properties = xml

  [Tallies]
    [Mesh]
      type = MeshTally
      score = kappa_fission

      estimator = 'collision'

      # The global tally check is disabled because we have a loosely fitting unstructured mesh tally.
      normalize_by_global_tally = false
    []
  []
[]

[Postprocessors]
  [pebble_kf]
    type = PointValue
    variable = kappa_fission
    point = '0.75 0.75 0.375'
  []
[]

[Executioner]
  type = Steady
[]

[Outputs]
  csv = true
  execute_on = timestep_end
[]
