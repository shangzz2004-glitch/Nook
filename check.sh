#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
CHECK_DIR="$(mktemp -d -t projectshelf-check)"
trap 'rm -rf "$CHECK_DIR"' EXIT
source_dir=Sources/ProjectShelf
core=($source_dir/{WorkflowModels,AnnotationModels,MediaModels,ThumbnailModels,BrowserEngine,BrowserLayout,Models,PathRewriter,FileMoves,IconPlacement}.swift)
services=($core $source_dir/{PersistenceCoordinator,ConnectionResolver,DirectoryWatcher,IncrementalScanner,ScanCoordinator,MediaExtractor,MediaMetadataService,ThumbnailDiskCache,ThumbnailService,ProjectRelocation,MutationCoordinator,AppearanceOptions,AnnotationStore,WorkflowStore,Store}.swift)
run_check() {
    local target="$1"
    shift
    swiftc -swift-version 5 -Onone "$@" -o "$CHECK_DIR/$target"
    "$CHECK_DIR/$target"
}
run_check LegacyCore $core Checks/main.swift
run_check LegacySession $services Checks/SessionChecks.swift
run_check LegacyHotKey $source_dir/{WorkflowModels,GlobalHotKey}.swift Checks/HotKeyChecks.swift
run_check CompatibilityChecks $services Checks/TestSupport.swift Checks/CompatibilityChecks.swift
run_check AnnotationChecks $services Checks/TestSupport.swift Checks/AnnotationChecks.swift
run_check BrowserChecks $core Checks/BrowserChecks.swift
run_check MediaChecks $services Checks/{TestSupport,MediaFixtures,MediaChecks}.swift
run_check ThumbnailChecks $services Checks/{TestSupport,MediaFixtures,ThumbnailChecks}.swift
run_check RelocationChecks $services Checks/{TestSupport,RelocationChecks}.swift
run_check IncrementalChecks $services Checks/{TestSupport,IncrementalChecks}.swift
run_check MutationChecks $services Checks/{TestSupport,MediaFixtures,MutationChecks}.swift
run_check ConcurrencyChecks $services Checks/{TestSupport,ConcurrencyChecks}.swift
run_check PerformanceChecks $services Checks/{TestSupport,PerformanceChecks}.swift
