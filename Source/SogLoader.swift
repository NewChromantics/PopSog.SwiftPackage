import Foundation
import Metal




// SOG file format can be either:
// 1. Binary format with header (32 bytes):
//    - Magic number: "SOG\0" (4 bytes)
//    - Version: UInt32 (4 bytes)
//    - Splat count: UInt32 (4 bytes)
//    - SH degree: UInt32 (4 bytes) - 0, 1, 2, or 3
//    - Reserved: 16 bytes
//    - Data: Per splat - position(3) + scale(3) + rotation(4) + opacity(1) + SH coefficients
//
// 2. ZIP archive containing WebP images (parsed using SOGWebPParser)
public func ParseSog(url: URL,onAsyncLoadUpdateState:@escaping @MainActor (String)->Void) async throws -> SplatData
{
	let data = try Data(contentsOf: url)
	
	print("GaussianSplatLoader: SOG file size: \(data.count) bytes")
	
	// Check if this is a ZIP file (starts with PK signature)
	let pkSignature = Data([0x50, 0x4B]) // "PK"
	if data.count >= 2 && data.prefix(2) == pkSignature
	{
		print("GaussianSplatLoader: detected ZIP archive (WebP-based SOG format)")
		return try await parseSOGWebP(url: url,onAsyncLoadUpdateState:onAsyncLoadUpdateState)
	}
	
	let header = try SogHeader(from: data)
	let sphericalHarmonicFloatsPerVertex = try header.sphericalHarmonicFloatsPerVertex
	var vertexMap = SogVertexMap()
	vertexMap.floatsPerVertex += UInt32(sphericalHarmonicFloatsPerVertex)
	
	let splatCount = Int(header.splatCount)
	let expectedDataSize = SogHeader.headerSize + (splatCount * Int(vertexMap.floatsPerVertex) * MemoryLayout<Float>.size)

	guard data.count >= expectedDataSize else
	{
		throw SogError.corruptedData("Not enough data x\(data.count) for expected x\(expectedDataSize)") 
	}
	
	//	extract interleaved float data
	var interleaved = [Float](repeating: 0, count: splatCount * Int(vertexMap.floatsPerVertex))
	data.withUnsafeBytes
	{
		(buffer: UnsafeRawBufferPointer) in
		let floatBuffer = buffer.baseAddress!.advanced(by: SogHeader.headerSize).assumingMemoryBound(to: Float.self)
		interleaved.withUnsafeMutableBufferPointer
		{
			dest in
			dest.baseAddress!.initialize(from: floatBuffer, count: splatCount * Int(vertexMap.floatsPerVertex))
		}
	}
	
	
	return SplatData(vertexMap:vertexMap, sphericalHarmonicsFloats: sphericalHarmonicFloatsPerVertex,interleaved: interleaved, opacityIsLogit: true, scaleisLogarithmic: true, diffuseColourGammaSpace: false)
}

// Parse SOG files in WebP format (ZIP archive) using the PlayCanvas spec-compliant decoder
func parseSOGWebP(url: URL,onAsyncLoadUpdateState:@escaping @MainActor (String)->Void) async throws -> SplatData
{
	// Use the spec-compliant PlayCanvas SOG decoder
	await onAsyncLoadUpdateState("Decode sog scene")
	let scene = try SOGDecoder.decode(contentsOf: url)
	
	// Log any warnings from the decoder
	for warning in scene.warnings
	{
		print("GaussianSplatLoader: SOG warning - \(warning)")
	}
	
	// Calculate spherical harmonics size
	// SOG stores SH0 (DC) in colors array, and optional higher-order in sh
	let shFloats: Int
	if let sh = scene.sh
	{
		// Total SH coefficients = DC (3) + AC coefficients
		print("todo: restore coeffcients")
		shFloats = 3 //+ (sh.coefficientsPerChannel * 3)
	}
	else
	{
		shFloats = 3 // Just DC
	}
	
	var vertexMap = SogVertexMap()
	vertexMap.floatsPerVertex += UInt32(shFloats - 3)
	
	
	do
	{
		guard let device = MTLCreateSystemDefaultDevice() else
		{
			throw MetalError("No metal device")
		}
		let kernel = try SplatInterleavedEncoderKernel(device: device, metalLibraryBundle: Bundle.module)
		let interleaved = try kernel.Interleave(positions: scene.positions, scales: scene.scales, quaternionWxyzs: scene.rotations, diffuseColours: scene.colors, opacitys: scene.opacities, vertexMap: vertexMap)
		return SplatData(vertexMap: vertexMap, sphericalHarmonicsFloats: shFloats, interleaved: interleaved, opacityIsLogit: false, scaleisLogarithmic: false, diffuseColourGammaSpace:true)
	}
	catch
	{
		print(error.localizedDescription)
	}
	
	let floatsPerSplat = Int(vertexMap.floatsPerVertex)
	var interleaved = Array(repeating: Float(0), count: scene.count * floatsPerSplat)
	await onAsyncLoadUpdateState("Allocating floats")
	interleaved.reserveCapacity(scene.count * floatsPerSplat)
	
	for splatIndex in 0..<scene.count
	{
		if splatIndex % 1000 == 0
		{
			let percent = ( Float(splatIndex) / Float(scene.count) ) * 100.0
			await onAsyncLoadUpdateState("Writing interleaved splat #\(splatIndex) \(Int(percent))%")
		}
		
		let i = splatIndex * floatsPerSplat
		
		let pos = scene.positions[splatIndex]
		let scale = scene.scales[splatIndex]
		let rot = scene.rotations[splatIndex]
		let opacity = scene.opacities[splatIndex]
	
		// SH0 colors (DC component)
		// SOG provides these as gamma-space colors: 0.5 + dc * SH_C0
		// We need to convert back to the DC coefficient for RealityKit
		let shC0: Float = 0.28209479177387814
		var colour = scene.colors[splatIndex]
		colour.x = (colour.x - 0.5) / shC0
		colour.y = (colour.y - 0.5) / shC0
		colour.z = (colour.z - 0.5) / shC0

		interleaved[i + Int(vertexMap.positionX)] = pos.x
		interleaved[i + Int(vertexMap.positionX)] = pos.y
		interleaved[i + Int(vertexMap.positionX)] = pos.z
		
		interleaved[i + Int(vertexMap.scaleX)] = scale.x
		interleaved[i + Int(vertexMap.scaleY)] = scale.y
		interleaved[i + Int(vertexMap.scaleZ)] = scale.z
		
		interleaved[i + Int(vertexMap.quaternionW)] = rot[0] // w (real part)
		interleaved[i + Int(vertexMap.quaternionX)] = rot[1] // x
		interleaved[i + Int(vertexMap.quaternionY)] = rot[2] // y
		interleaved[i + Int(vertexMap.quaternionZ)] = rot[3] // z
		
		//let clampedOpacity = min(max(opacity, 0.001), 0.999) // Avoid infinities
		//let logit = log(clampedOpacity / (1.0 - clampedOpacity))
		//interleaved.append(logit)
		interleaved[i + Int(vertexMap.opacity)] = opacity
		
		interleaved[i + Int(vertexMap.diffuseColourR)] = colour.x
		interleaved[i + Int(vertexMap.diffuseColourG)] = colour.y
		interleaved[i + Int(vertexMap.diffuseColourB)] = colour.z 
		
		/*
		// Higher-order SH coefficients (if present)
		if let sh = scene.sh
		{
			let coeffs = sh.coefficients(forGaussian: splatIndex)
			for coeff in coeffs
			{
				interleaved.append(coeff.x)
				interleaved.append(coeff.y)
				interleaved.append(coeff.z)
			}
		}*/
	}
	
	return SplatData(vertexMap: vertexMap, sphericalHarmonicsFloats: shFloats, interleaved: interleaved, opacityIsLogit: false, scaleisLogarithmic: false, diffuseColourGammaSpace:false)
}
