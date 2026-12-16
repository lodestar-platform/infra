# N6.2: the node subnet got a role noun (the module holds two subnetworks). The first plan after the rename
# shows this move and nothing else. Remove the block once every state that held the old address has been applied.

moved {
  from = google_compute_subnetwork.this
  to   = google_compute_subnetwork.nodes
}
