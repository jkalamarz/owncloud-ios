//
//  ImageDisplayViewController.swift
//  ownCloud
//
//  Created by Pablo Carrascal on 17/10/2018.
//  Copyright © 2018 ownCloud GmbH. All rights reserved.
//

/*
 * Copyright (C) 2018, ownCloud GmbH.
 *
 * This code is covered by the GNU Public License Version 3.
 *
 * For distribution utilizing Apple mechanisms please see https://owncloud.org/contribute/iOS-license-exception/
 * You should have received a copy of this license along with this program. If not, see <http://www.gnu.org/licenses/gpl-3.0.en.html>.
 *
 */

import UIKit
import ownCloudSDK
import ownCloudAppShared

class ImageDisplayViewController : DisplayViewController {

	private let max_zoom_divider: CGFloat = 3.0
	private let activityIndicatorHeight: CGFloat = 50.0

	private let serialQueue: DispatchQueue = DispatchQueue(label: "decode queue")

	// MARK: - Instance variables
	var scrollView: ImageScrollView?

	var activityIndicatorView: UIActivityIndicatorView = {
		let activityIndicator = UIActivityIndicatorView(style: .medium)
		activityIndicator.translatesAutoresizingMaskIntoConstraints = false
		return activityIndicator
	}()

	// MARK: - Gesture recognizers
	var tapToZoomGestureRecognizer : UITapGestureRecognizer!
	var showHideBarsTapGestureRecognizer: UITapGestureRecognizer!

	// MARK: - View controller lifecycle

	override func viewDidDisappear(_ animated: Bool) {
		super.viewDidAppear(animated)

		scrollView?.setZoomScale(scrollView!.minimumZoomScale, animated: true)
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		scrollView?.updateScaleForRotation(size: self.view!.bounds.size)
	}

	// MARK: - Decoding & decoded image cache
	private static let decodedImageCache: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		cache.countLimit = 5
		cache.totalCostLimit = 150 * 1024 * 1024 // 150 MB of decoded pixel data
		return cache
	}()

	private static let predecodeQueue: DispatchQueue = DispatchQueue(label: "com.owncloud.image-predecode", qos: .utility)

	static func maxPixelSize(for size: CGSize) -> Int {
		return Int(max(size.width, size.height) * UIScreen.main.scale)
	}

	private static func cacheKey(for item: OCItem, maxPixelSize: Int) -> NSString? {
		guard let localID = item.localID else { return nil }
		return "\(localID)|\(item.eTag ?? "")|\(maxPixelSize)" as NSString
	}

	static func cachedImage(for item: OCItem, maxPixelSize: Int) -> UIImage? {
		guard let key = cacheKey(for: item, maxPixelSize: maxPixelSize) else { return nil }
		return decodedImageCache.object(forKey: key)
	}

	private static func storeInCache(_ image: CGImage, for item: OCItem, maxPixelSize: Int) {
		guard let key = cacheKey(for: item, maxPixelSize: maxPixelSize) else { return }
		decodedImageCache.setObject(UIImage(cgImage: image), forKey: key, cost: image.bytesPerRow * image.height)
	}

	/// Decodes the image at `url`, downsampled so its longest side is at most `maxPixelSize` pixels. Synchronous - call on a background queue.
	static func downsample(url: URL, maxPixelSize: Int) -> CGImage? {
		let imageSourceOptions = [kCGImageSourceShouldCache: true] as CFDictionary

		guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, imageSourceOptions) else {
			return nil
		}

		let downsampleOptions = [kCGImageSourceCreateThumbnailFromImageAlways: true,
					 kCGImageSourceShouldCacheImmediately: true,
					 kCGImageSourceCreateThumbnailWithTransform: true,
					 kCGImageSourceThumbnailMaxPixelSize: maxPixelSize] as [CFString : Any] as CFDictionary

		return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, downsampleOptions)
	}

	/// Decodes the local copy of `item` in the background and keeps the result in the cache, so that a viewer for it can display it right away
	static func predecode(item: OCItem, fileURL: URL, viewSize: CGSize) {
		let maxPixelSize = maxPixelSize(for: viewSize)

		guard maxPixelSize > 0, cachedImage(for: item, maxPixelSize: maxPixelSize) == nil else {
			return
		}

		predecodeQueue.async {
			guard cachedImage(for: item, maxPixelSize: maxPixelSize) == nil else { return }

			if let image = downsample(url: fileURL, maxPixelSize: maxPixelSize) {
				storeInCache(image, for: item, maxPixelSize: maxPixelSize)
			}
		}
	}

	func downSampleImage(completion:@escaping (_ downsampledImage:CGImage?) -> Void) {
		if let source = itemDirectURL {
			let maxPixelSize = ImageDisplayViewController.maxPixelSize(for: self.view.bounds.size)
			let item = self.item

			serialQueue.async {
				let downsampledImage = ImageDisplayViewController.downsample(url: source, maxPixelSize: maxPixelSize)

				if let downsampledImage, let item {
					ImageDisplayViewController.storeInCache(downsampledImage, for: item, maxPixelSize: maxPixelSize)
				}

				OnMainThread {
					completion(downsampledImage)
				}
			}
		}
	}

	// MARK: - Specific view

	override func renderItem(completion: @escaping (Bool) -> Void) {
		if itemDirectURL != nil {
			if let item, let cachedImage = ImageDisplayViewController.cachedImage(for: item, maxPixelSize: ImageDisplayViewController.maxPixelSize(for: self.view.bounds.size)) {
				// Pre-decoded image available => show it right away
				display(image: cachedImage)
				completion(true)
				return
			}

			activityIndicatorView.startAnimating()

			downSampleImage {(downsampledImage) in
				self.activityIndicatorView.stopAnimating()

				if let downsampledImage {
					self.display(image: UIImage(cgImage: downsampledImage))
					completion(true)
				} else {
					completion(false)
				}
			}

		} else {
			let alert = ThemedAlertController(with: OCLocalizedString("Error", nil), message: OCLocalizedString("Could not get the picture", nil), okLabel: "OK")
			self.parent?.present(alert, animated: true) {
				self.parent?.dismiss(animated: true)
			}
		}
	}

	private func display(image: UIImage) {
		if self.scrollView == nil {
			self.scrollView = ImageScrollView(frame: .zero)
			self.scrollView?.translatesAutoresizingMaskIntoConstraints = false

			self.view.addSubview(self.scrollView!)
			NSLayoutConstraint.activate([
				self.scrollView!.leftAnchor.constraint(equalTo: self.view.leftAnchor),
				self.scrollView!.rightAnchor.constraint(equalTo: self.view.rightAnchor),
				self.scrollView!.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
				self.scrollView!.topAnchor.constraint(equalTo: self.view.topAnchor)
				])

			self.scrollView?.addSubview(self.activityIndicatorView)
			NSLayoutConstraint.activate([
				self.activityIndicatorView.centerYAnchor.constraint(equalTo: self.scrollView!.centerYAnchor),
				self.activityIndicatorView.centerXAnchor.constraint(equalTo: self.scrollView!.centerXAnchor),
				self.activityIndicatorView.heightAnchor.constraint(equalToConstant: self.activityIndicatorHeight),
				self.activityIndicatorView.widthAnchor.constraint(equalTo: self.activityIndicatorView.heightAnchor)
				])

			self.scrollView?.display(image: image, inSize: self.view.bounds.size)

			self.tapToZoomGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapToZoom))
			self.tapToZoomGestureRecognizer.numberOfTapsRequired = 2
			self.scrollView?.addGestureRecognizer(self.tapToZoomGestureRecognizer)

			self.showHideBarsTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.showHideBars))
			self.scrollView?.addGestureRecognizer(self.showHideBarsTapGestureRecognizer)

			self.tapToZoomGestureRecognizer.delegate = self
			self.showHideBarsTapGestureRecognizer.delegate = self
			self.supportsFullScreenMode = true
		} else {
			self.scrollView?.display(image: image, inSize: self.view.bounds.size)
		}
	}

	// MARK: - Frame changes
	override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
		super.viewWillTransition(to: size, with: coordinator)
		self.scrollView?.updateScaleForRotation(size: size)
	}

	// MARK: - Gesture recognizers actions.
	@objc func tapToZoom() {
		if scrollView!.zoomScale != scrollView!.minimumZoomScale {
			scrollView!.setZoomScale(scrollView!.minimumZoomScale, animated: true)
		} else {
			scrollView!.setZoomScale(scrollView!.maximumZoomScale / max_zoom_divider, animated: true)
		}

		setNeedsUpdateOfHomeIndicatorAutoHidden()
	}

	@objc func showHideBars() {
		guard let navigationController = navigationController else {
			return
		}

		if !navigationController.isNavigationBarHidden {
			navigationController.setNavigationBarHidden(true, animated: true)
		} else {
			navigationController.setNavigationBarHidden(false, animated: true)
		}
		isFullScreenModeEnabled = navigationController.isNavigationBarHidden

		setNeedsUpdateOfHomeIndicatorAutoHidden()
	}

	override var prefersHomeIndicatorAutoHidden: Bool {
		guard let navigationController = navigationController else {
			return false
		}

		guard scrollView != nil else {
			return false
		}

		guard navigationController.isNavigationBarHidden else {
			return false
		}

		return true
	}
}

// MARK: - Display Extension.
extension ImageDisplayViewController: DisplayExtension {
	private static let supportedFormatsRegex = try? NSRegularExpression(pattern: "\\A((image/(?!(gif|svg*))))", options: .caseInsensitive)

	static var customMatcher: OCExtensionCustomContextMatcher? = { (context, defaultPriority) in

		guard let regex = supportedFormatsRegex else { return .noMatch }

		if let mimeType = context.location?.identifier?.rawValue {
			let matches = regex.numberOfMatches(in: mimeType, options: .reportCompletion, range: NSRange(location: 0, length: mimeType.count))

			if matches > 0 {
				return .locationMatch
			}
		}

		return .noMatch
	}

	static var displayExtensionIdentifier: String = "org.owncloud.image"
	static var supportedMimeTypes: [String]?
	static var features: [String : Any]? = [FeatureKeys.canEdit : false]
}

// MARK: - Gesture recognizer delegete.
extension ImageDisplayViewController: UIGestureRecognizerDelegate {

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		if gestureRecognizer == tapToZoomGestureRecognizer,
		   scrollView?.hasActiveImageAnalysisSelection == true, // allow selection when VisionKit image analysis is active
		   let otherGestureRecognizer = otherGestureRecognizer as? UITapGestureRecognizer,
		   otherGestureRecognizer.numberOfTapsRequired == 2 {
			return true
		}

		if gestureRecognizer === tapToZoomGestureRecognizer && otherGestureRecognizer === showHideBarsTapGestureRecognizer {
			return true
		}

		return false
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		if gestureRecognizer === tapToZoomGestureRecognizer && otherGestureRecognizer === showHideBarsTapGestureRecognizer {
			return false
		}

		if gestureRecognizer === showHideBarsTapGestureRecognizer && otherGestureRecognizer === tapToZoomGestureRecognizer {
			return false
		}

		return true
	}
}
