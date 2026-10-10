// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.


import PackageDescription



let package = Package(
	name: "PopSog",
	
	platforms: [
		.iOS(.v18),	
		.macOS(.v15)	
	],
	

	products: [
		.library(
			name: "PopSog",
			targets: [
				"PopSog"
			]),
	],
	
	dependencies: [
		.package(url: "https://github.com/NewChromantics/ApplePlatformPolyfill.SwiftPackage", branch: "main"),
		.package(url: "https://github.com/NewChromantics/PopCommon.SwiftPackage", branch: "main")
	],
	
	targets: [

		.target(
			name: "PopSog",
			dependencies: [
				.product(name: "ApplePlatformPolyfill", package: "ApplePlatformPolyfill.SwiftPackage"),
				.product(name: "PopCommon", package: "PopCommon.SwiftPackage")
			]
		)
	]
)
