import software.Detonation
import software.BuddyBlocks
import hardware.Network
import software.Expansion
import software.Behemoth
import software.Evolution
import software.Converged
import software.Infrastructure
import software.DetonationState

open Revolution


def main : IO Unit := do
  let hardware : Hardware := ⟨⟨.arm64, [⟨0, [0, 1]⟩]⟩, [0, 1],
    [⟨0, .disk ⟨512⟩⟩, ⟨1, .networkCard ⟨1000⟩⟩, ⟨2, .gpu ⟨8⟩⟩],
    ⟨Platform.requirements true true⟩⟩
  let app := prepare 1 [0] []
  let driver := prepare 2 [0, 1] [0]
  let owner : Owner := ⟨[app, driver]⟩
  let reactor : Reactor := ⟨0, owner.routines⟩
  let physicalTarget : HAL.Target := .bareMetal hardware "example-board"
  let virtualTarget : HAL.Target := .virtualMachine ⟨.kvmQemu, hardware, true⟩
  let physicalOS : OS := ⟨HAL.adapt physicalTarget, owner, [reactor]⟩
  let guestOS : OS := ⟨HAL.adapt virtualTarget, ⟨[]⟩, []⟩
  let ring := send [] ⟨app.id, driver.id, 42⟩
  let allocation := BuddyBlocks.allocate 2 1 .free
  let node : Detonation.Node := ⟨0, physicalTarget, physicalOS⟩
  let secondNode : Detonation.Node := ⟨1, virtualTarget, guestOS⟩
  let thirdNode : Detonation.Node := ⟨2, physicalTarget, physicalOS⟩
  let network : LocalNetwork.Network := ⟨[node, secondNode, thirdNode]⟩
  let initialCluster : Detonation.Cluster := ⟨"cluster-public-key", [node], []⟩
  let cluster := (Detonation.join initialCluster secondNode "cluster-public-key").getD initialCluster
  let tree : Detonation.RutineSet := ⟨0, [app, driver]⟩
  let placement := Detonation.place cluster tree 1
  let config : Detonation.Configuration :=
    ⟨Detonation.configEntity "config-definition-hash" .empty, [0, 1], [tree], []⟩
  let localState : Detonation.LocalState := ⟨0, .joined, none⟩
  let updatedState := Detonation.applyTrustedDecision localState ⟨⟨1, config⟩⟩
  let otherCluster : Detonation.Cluster := ⟨"other-cluster-key", [thirdNode], []⟩
  let platform : Expansion.Platform := ⟨[cluster, otherCluster], []⟩
  let gateNode : Detonation.Node := ⟨3, physicalTarget, physicalOS⟩
  let evolutionNode : Detonation.Node := ⟨4, virtualTarget, guestOS⟩
  let infrastructure : Infrastructure.Network := ⟨[
    ⟨cluster, .ground⟩,
    ⟨otherCluster, .expansion⟩,
    ⟨⟨"gate-key", [gateNode], []⟩, .gate⟩,
    ⟨⟨"evolution-key", [evolutionNode], []⟩, .evolution⟩]⟩
  let assignment := Expansion.assign platform tree "cluster-public-key"
  let orders : Behemoth.Entity := ⟨"orders", "orders-definition-hash", .table,
    .block ⟨"orders-block-hash", 4⟩⟩
  let ordersIndex : Behemoth.Index := ⟨⟨"orders-by-customer", "index-definition-hash",
    .treeKV, .empty⟩, "orders"⟩
  let behemoth : Behemoth.Engine := ⟨[orders], [ordersIndex], [], []⟩
  let ordersVersion : Behemoth.EntityVersion := ⟨orders.name, orders.root⟩
  let orderLocations : Expansion.BlockLocation := ⟨⟨"orders-block-hash", 4⟩, [cluster.publicKey]⟩
  let documentsService : Converged.Service := ⟨"documents-service", ["documents"]⟩
  let contract : Evolution.Contract := ⟨"example-contract", tree⟩
  let transaction : Evolution.Transaction :=
    ⟨"tx-1", "sender-key", "signature", contract.id, ⟨"input-block-hash", 4⟩⟩
  let ledger : Evolution.Ledger := ⟨[⟨"validator-key"⟩], [contract], [transaction], []⟩
  let citadel : Infrastructure.Citadel := ⟨platform, ledger⟩
  let document : Converged.ObjectType := ⟨"Document", "documents"⟩
  let files : Converged.Surface := ⟨"Files", [⟨"Documents", "documents-service",
    [⟨document, ["document-1", "document-2"], [.display, .create]⟩]⟩]⟩
  let presentations : List Converged.Presentation :=
    [⟨.desktop, .browser⟩, ⟨.laptop, .browser⟩,
     ⟨.smartphone, .mobileWebView .ios⟩, ⟨.smartphone, .mobileWebView .android⟩,
     ⟨.smartphone, .mobileWebView .harmonyOS⟩,
     ⟨.embedded, .revolution Converged.revolutionBrowser⟩]
  let ui : Converged.Framework := ⟨⟨.smartphone, .mobileWebView .android⟩, .platform, [files], []⟩
  let loadedUI := Converged.loadSurface ui "Files"
  IO.println s!"Local network node IDs: {repr (network.nodes.map (fun n => n.id))}"
  IO.println s!"Cluster node IDs: {repr (cluster.nodes.map (fun n => n.id))}"
  IO.println s!"Local configuration revision: {repr (updatedState.snapshot.map (fun s => s.revision))}"
  IO.println s!"Infrastructure node types: {repr (infrastructure.nodes.map (fun n => n.kind))}"
  IO.println s!"Expansion assignment: {repr (assignment.map (fun p => p.assignments))}"
  IO.println s!"Evolution transactions: {repr (citadel.evolution.transactions.map (fun t => t.id))}"
  IO.println s!"Converged loaded: {repr (loadedUI.map (fun f => f.loaded.map (fun s => s.name)))}"
  IO.println s!"Converged presentations: {repr presentations}"
  IO.println s!"Behemoth entities: {repr (behemoth.entities.map (fun e => e.name))}"
  IO.println s!"Entity version: {ordersVersion.entityName}; block clusters: {repr orderLocations.clusterKeys}; service: {documentsService.name}"
  IO.println s!"Behemoth index: {repr ordersIndex.entity.name} -> {repr ordersIndex.targetName}"
  IO.println s!"Detonation placement: {repr (placement.map (fun c => c.placements))}"
  IO.println s!"BuddyBlocks allocation (8 KiB from 16 KiB): {repr allocation}"
  IO.println s!"Hardware: {repr hardware}"
  IO.println s!"Physical HAL: {repr physicalOS.hal.platform}; VM HAL: {repr guestOS.hal.platform}"
  IO.println s!"Missing platform capabilities: {repr (Platform.missing hardware.capabilities true true)}"
  IO.println s!"Reactor step: {repr (step reactor)}"
  IO.println s!"Ring: {repr ring}"
  IO.println s!"App can access segment 1: {canAccessMemory app 1}"
