import ConduitCore
import Foundation

/// Binds the plain-file profile store and goal workspaces to the app's Application Support root.
enum ProfileService {
    static var store: ProfileStore { ProfileStore(root: AppSupportJSON.rootURL) }
    static var workspace: GoalWorkspace { GoalWorkspace(root: AppSupportJSON.rootURL) }
    /// Folder handed to the sidecar so it keeps goal state and files beside the profile.
    static var goalsRoot: URL { workspace.goalsRoot }
}
