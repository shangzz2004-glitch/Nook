import Foundation

struct MutationContext {
    let projectID: UUID?
    let root: URL
    let target: URL
    let rootIdentity: FileIdentity
    let targetIdentity: FileIdentity
    let id = UUID()

    init(projectID: UUID?, root: URL, target: URL) throws {
        self.projectID = projectID
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.target = target.resolvingSymlinksInPath().standardizedFileURL
        rootIdentity = try FileIdentity.read(self.root)
        targetIdentity = try FileIdentity.read(self.target)
    }

    func validate() throws {
        guard try FileIdentity.read(root) == rootIdentity,
              try FileIdentity.read(target) == targetIdentity else {
            throw FileMoves.failure("原项目或目标文件夹已经改变，请重新选择。")
        }
    }
}
