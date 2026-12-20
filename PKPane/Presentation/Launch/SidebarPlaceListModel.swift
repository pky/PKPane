import AppKit
import Foundation
import Observation

private func defaultSidebarMountedVolumes() -> [SidebarPlaceEnumerator.VolumeInfo] {
  let resourceKeys: Set<URLResourceKey> = [
    .volumeLocalizedNameKey,
    .volumeIsLocalKey,
    .volumeIsRootFileSystemKey,
    .volumeIsInternalKey,
    .volumeIsRemovableKey,
    .volumeIsEjectableKey,
    .volumeAvailableCapacityKey,
  ]
  let volumeURLs =
    FileManager.default.mountedVolumeURLs(
      includingResourceValuesForKeys: Array(resourceKeys),
      options: [.skipHiddenVolumes]) ?? []

  return volumeURLs.compactMap { url in
    guard let values = try? url.resourceValues(forKeys: resourceKeys) else {
      return nil
    }
    return SidebarPlaceEnumerator.VolumeInfo(
      url: url,
      localizedName: values.volumeLocalizedName,
      isLocal: values.volumeIsLocal ?? false,
      isRootFileSystem: values.volumeIsRootFileSystem ?? false,
      isInternal: values.volumeIsInternal ?? false,
      isRemovable: values.volumeIsRemovable ?? false,
      isEjectable: values.volumeIsEjectable ?? false,
      availableCapacity: values.volumeAvailableCapacity.map(Int64.init))
  }
}

private func defaultSidebarVolumeCapacities() -> [String: Int64] {
  let volumeURLs =
    FileManager.default.mountedVolumeURLs(
      includingResourceValuesForKeys: [.volumeAvailableCapacityKey],
      options: [.skipHiddenVolumes]) ?? []

  var capacities: [String: Int64] = [:]
  for url in volumeURLs {
    guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
      let capacity = values.volumeAvailableCapacity
    else {
      continue
    }
    capacities[url.standardizedFileURL.path] = Int64(capacity)
  }
  return capacities
}

private func defaultSidebarCloudStorageDirectories() -> [URL] {
  let cloudStorageURL = UserHomeDirectory.current
    .appending(path: "Library/CloudStorage")
  return
    (try? FileManager.default.contentsOfDirectory(
      at: cloudStorageURL,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles]))?.filter { url in
      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    } ?? []
}

/// Finder準拠のサイドバー項目をボリューム通知に合わせて更新する。
@Observable
@MainActor
final class SidebarPlaceListModel {
  private let notificationCenter: NotificationCenter
  private let mountedVolumesProvider: () -> [SidebarPlaceEnumerator.VolumeInfo]
  private let volumeCapacitiesProvider: @Sendable () -> [String: Int64]
  private let volumeCapacityQueue = DispatchQueue(label: "com.pky.PKPane.sidebar-volume-capacity")
  private let cloudStorageDirectoriesProvider: () -> [URL]
  private let homeDirectory: URL
  private let fileExists: (URL) -> Bool
  private let displayNameProvider: (URL) -> String
  private var notificationTokens: [NSObjectProtocol] = []
  @ObservationIgnored private var unmountedVolumePaths: Set<String> = []
  @ObservationIgnored private var isRefreshingAvailableCapacities = false
  @ObservationIgnored private var reloadGeneration: UInt64 = 0

  /// Finderの「場所」に表示するローカルボリュームと他社クラウドストレージ。
  private(set) var places: [SidebarPlace] = []
  /// Finderの「場所」に表示するiCloud Drive。
  private(set) var iCloudDrive: SidebarPlace?
  /// ローカル・ネットワークを問わず、取得できたマウント済みボリュームの空き容量。
  private(set) var availableCapacityByVolumePath: [String: Int64] = [:]

  init(
    notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    mountedVolumesProvider: @escaping () -> [SidebarPlaceEnumerator.VolumeInfo] = {
      defaultSidebarMountedVolumes()
    },
    volumeCapacitiesProvider: @escaping @Sendable () -> [String: Int64] = {
      defaultSidebarVolumeCapacities()
    },
    cloudStorageDirectoriesProvider: @escaping () -> [URL] = {
      defaultSidebarCloudStorageDirectories()
    },
    homeDirectory: URL = UserHomeDirectory.current,
    fileExists: @escaping (URL) -> Bool = { url in
      FileManager.default.fileExists(atPath: url.path)
    },
    displayNameProvider: @escaping (URL) -> String = { url in
      FileManager.default.displayName(atPath: url.path)
    }
  ) {
    self.notificationCenter = notificationCenter
    self.mountedVolumesProvider = mountedVolumesProvider
    self.volumeCapacitiesProvider = volumeCapacitiesProvider
    self.cloudStorageDirectoriesProvider = cloudStorageDirectoriesProvider
    self.homeDirectory = homeDirectory
    self.fileExists = fileExists
    self.displayNameProvider = displayNameProvider
  }

  func start() {
    guard notificationTokens.isEmpty else {
      return
    }

    let volumeNotifications: [Notification.Name] = [
      NSWorkspace.didMountNotification,
      NSWorkspace.didUnmountNotification,
      NSWorkspace.didRenameVolumeNotification,
    ]
    notificationTokens = volumeNotifications.map { name in
      notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] notification in
        let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
        let path = volumeURL?.standardizedFileURL.path
        MainActor.assumeIsolated {
          guard let self else { return }
          if let path {
            if name == NSWorkspace.didUnmountNotification {
              self.unmountedVolumePaths.insert(path)
            } else if name == NSWorkspace.didMountNotification {
              self.unmountedVolumePaths.remove(path)
            }
          }
          self.reload()
        }
      }
    }
    reload()
  }

  func stop() {
    notificationTokens.forEach(notificationCenter.removeObserver)
    notificationTokens.removeAll()
  }

  func availableCapacity(for volumeURL: URL) -> Int64? {
    availableCapacityByVolumePath[volumeURL.standardizedFileURL.path]
  }

  func refreshAvailableCapacities() {
    guard !isRefreshingAvailableCapacities else { return }
    isRefreshingAvailableCapacities = true
    let generation = reloadGeneration

    Task { [weak self, volumeCapacityQueue, volumeCapacitiesProvider] in
      let capacities: [String: Int64] = await withCheckedContinuation { continuation in
        // ネットワークボリュームの同期 I/O は専用キューで待つ。
        volumeCapacityQueue.async {
          continuation.resume(returning: volumeCapacitiesProvider())
        }
      }
      guard let self else { return }
      isRefreshingAvailableCapacities = false
      guard generation == reloadGeneration, capacities != availableCapacityByVolumePath else {
        return
      }
      availableCapacityByVolumePath = capacities
    }
  }

  isolated deinit {
    notificationTokens.forEach(notificationCenter.removeObserver)
  }

  private func reload() {
    reloadGeneration &+= 1
    let mountedVolumes = mountedVolumesProvider().filter {
      !unmountedVolumePaths.contains($0.url.standardizedFileURL.path)
    }
    availableCapacityByVolumePath = Dictionary(
      mountedVolumes.compactMap { volume in
        volume.availableCapacity.map { (volume.url.standardizedFileURL.path, $0) }
      },
      uniquingKeysWith: { _, latest in latest })
    var updatedPlaces = SidebarPlaceEnumerator.volumePlaces(from: mountedVolumes)
    iCloudDrive = SidebarPlaceEnumerator.iCloudDrivePlace(
      homeDirectory: homeDirectory,
      fileExists: fileExists)
    updatedPlaces += SidebarPlaceEnumerator.cloudStoragePlaces(
      directories: cloudStorageDirectoriesProvider(),
      displayNameProvider: displayNameProvider)
    places = updatedPlaces
  }

}
