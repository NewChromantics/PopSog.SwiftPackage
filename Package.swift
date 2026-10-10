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
	],
	
	targets: [

		.target(
			name: "PopSog"
		)
	]
)
