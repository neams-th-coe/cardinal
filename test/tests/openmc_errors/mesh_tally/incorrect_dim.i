[Mesh]
  [cmg]
    type = CartesianMeshGenerator
    dim = 1
    dx = '1.0'
    subdomain_id = '0'
  []

  allow_renumbering = false
[]

[Problem]
  type = OpenMCCellAverageProblem

  power = 100.0

  [Tallies/Mesh]
    type = MeshTally
  []
[]

[Executioner]
  type = Steady
[]
