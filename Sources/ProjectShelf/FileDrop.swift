import SwiftUI
import UniformTypeIdentifiers

struct FileDrop: DropDelegate {
    let store: Store
    var folder: String? = nil
    @Binding var targeted: Bool
    func validateDrop(info: DropInfo) -> Bool {
        store.dropDestination(folder: folder) != nil && !store.moving
            && info.hasItemsConforming(to: [UTType.fileURL])
    }
    func dropEntered(info: DropInfo) { targeted = validateDrop(info: info) }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .move : .forbidden)
    }
    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard validateDrop(info: info), let destination = store.dropDestination(folder: folder) else { return false }
        store.receiveDrop(info.itemProviders(for: [UTType.fileURL]), into: destination)
        return true
    }
}
