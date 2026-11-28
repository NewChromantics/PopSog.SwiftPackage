/*
 
	Library entry for now
 
*/
import Foundation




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
	let floatsPerSplat = SplatData.fixedFloatsPerSplat + sphericalHarmonicFloatsPerVertex
	let splatCount = Int(header.splatCount)
	let expectedDataSize = SogHeader.headerSize + (splatCount * floatsPerSplat * MemoryLayout<Float>.size)

	guard data.count >= expectedDataSize else
	{
		throw SogError.corruptedData("Not enough data x\(data.count) for expected x\(expectedDataSize)") 
	}
	
	//	extract interleaved float data
	var interleaved = [Float](repeating: 0, count: splatCount * floatsPerSplat)
	data.withUnsafeBytes
	{
		(buffer: UnsafeRawBufferPointer) in
		let floatBuffer = buffer.baseAddress!.advanced(by: SogHeader.headerSize).assumingMemoryBound(to: Float.self)
		interleaved.withUnsafeMutableBufferPointer
		{
			dest in
			dest.baseAddress!.initialize(from: floatBuffer, count: splatCount * floatsPerSplat)
		}
	}
	
	return SplatData(sphericalHarmonicsFloats: sphericalHarmonicFloatsPerVertex,interleaved: interleaved, opacityIsLogit: true, scaleisLogarithmic: true, diffuseColourGammaSpace: false)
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
		shFloats = 3 + (sh.coefficientsPerChannel * 3)
	}
	else
	{
		shFloats = 3 // Just DC
	}
	
	// Layout: position(3) + scale(3) + rotation(4) + opacity(1) + SH coefficients
	let floatsPerSplat = 11 + shFloats
	
	var interleaved: [Float] = []
	await onAsyncLoadUpdateState("Allocating floats")
	interleaved.reserveCapacity(scene.count * floatsPerSplat)
	
	for i in 0..<scene.count
	{
		if i % 1000 == 0
		{
			let percent = ( Float(i) / Float(scene.count) ) * 100.0
			await onAsyncLoadUpdateState("Writing interleaved splat #\(i) \(Int(percent))%")
		}
		
		let pos = scene.positions[i]
		interleaved.append(pos.x)
		interleaved.append(pos.y)
		interleaved.append(pos.z)
		
		let scale = scene.scales[i]
		interleaved.append(scale.x)
		interleaved.append(scale.y)
		interleaved.append(scale.z)
		
		let rot = scene.rotations[i]
		interleaved.append(rot[0]) // w (real part)
		interleaved.append(rot[1]) // x
		interleaved.append(rot[2]) // y
		interleaved.append(rot[3]) // z
		
		let opacity = scene.opacities[i]
		//let clampedOpacity = min(max(opacity, 0.001), 0.999) // Avoid infinities
		//let logit = log(clampedOpacity / (1.0 - clampedOpacity))
		//interleaved.append(logit)
		interleaved.append(opacity)
		
		// SH0 colors (DC component)
		// SOG provides these as gamma-space colors: 0.5 + dc * SH_C0
		// We need to convert back to the DC coefficient for RealityKit
		let shC0: Float = 0.28209479177387814
		let color = scene.colors[i]
		interleaved.append((color.x - 0.5) / shC0)
		interleaved.append((color.y - 0.5) / shC0)
		interleaved.append((color.z - 0.5) / shC0)
		
		// Higher-order SH coefficients (if present)
		if let sh = scene.sh
		{
			let coeffs = sh.coefficients(forGaussian: i)
			for coeff in coeffs
			{
				interleaved.append(coeff.x)
				interleaved.append(coeff.y)
				interleaved.append(coeff.z)
			}
		}
	}
	
	return SplatData( sphericalHarmonicsFloats: shFloats, interleaved: interleaved, opacityIsLogit: false, scaleisLogarithmic: false, diffuseColourGammaSpace:true)
}
