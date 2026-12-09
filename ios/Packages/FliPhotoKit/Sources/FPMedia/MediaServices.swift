import FPCore
import Foundation

/// Everything media, wired once by the app and handed to the parts.
@MainActor
public final class MediaServices {
    public let source: any MediaSource
    public let library: MediaLibrary
    public let thumbnails: ThumbnailLoader
    public let fullImages: FullImageLoader
    public let sizes: ByteSizeIndex
    public let deleteQueue: DeleteQueue
    public let deleter: DeleteCommitter
    /// True for the generated 演示相册.
    public let isDemo: Bool

    public init(source: any MediaSource, store: AtelierStore, isDemo: Bool = false) {
        self.source = source
        self.isDemo = isDemo
        library = MediaLibrary(source: source)
        thumbnails = ThumbnailLoader(source: source)
        fullImages = FullImageLoader(source: source) { [weak store] in store?.iCloudOriginalsEnabled ?? false }
        sizes = ByteSizeIndex(source: source)
        deleteQueue = DeleteQueue(sizes: sizes)
        deleter = DeleteCommitter(queue: deleteQueue, library: library, store: store)
    }

    /// The system library (PhotoKit). On macOS (tests) there is no PhotoKit source: demo instead.
    public static func live(store: AtelierStore, repeatCount: Int = 1) -> MediaServices {
        #if canImport(UIKit) && canImport(Photos)
        let base: any MediaSource = PhotoKitSource()
        return MediaServices(source: repeatCount > 1 ? RepeatedSource(base, times: repeatCount) : base, store: store)
        #else
        return demo(store: store, repeatCount: repeatCount)
        #endif
    }

    /// The generated demo album; PhotoKit is never touched.
    public static func demo(store: AtelierStore, count: Int = 240, now: Date = Date(), repeatCount: Int = 1) -> MediaServices {
        let base: any MediaSource = DemoSource(count: count, now: now)
        return MediaServices(source: repeatCount > 1 ? RepeatedSource(base, times: repeatCount) : base, store: store, isDemo: true)
    }

    /// From the launch arguments: `-demo 1 [-demo-count N] [-repeat N]`.
    public static func make(options: LaunchOptions, store: AtelierStore) -> MediaServices {
        options.isDemo
            ? demo(store: store, count: options.demoCount, repeatCount: options.repeatCount)
            : live(store: store, repeatCount: options.repeatCount)
    }
}
