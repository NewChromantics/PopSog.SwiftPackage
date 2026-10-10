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
public func ParseSog(url: URL) async throws -> SplatData
{
	let data = try Data(contentsOf: url)
	
	print("GaussianSplatLoader: SOG file size: \(data.count) bytes")
	
	// Check if this is a ZIP file (starts with PK signature)
	let pkSignature = Data([0x50, 0x4B]) // "PK"
	if data.count >= 2 && data.prefix(2) == pkSignature
	{
		print("GaussianSplatLoader: detected ZIP archive (WebP-based SOG format)")
		return try parseSOGWebP(url: url)
	}
	
	// Parse header for binary format
	guard data.count >= 32 else
	{
		throw SogError.invalidHeader("file too small - need at least 32 bytes for header")
	}
	
	// Check magic number "SOG\0"
	let magicBytes = data.prefix(4)
	let expectedMagic = Data([0x53, 0x4F, 0x47, 0x00]) // "SOG\0"
	
	// Debug: print actual bytes
	let magicHex = magicBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
	let magicString = String(data: magicBytes, encoding: .utf8) ?? "(non-UTF8)"
	print("GaussianSplatLoader: Magic bytes: \(magicHex) (\(magicString))")
	
	guard magicBytes == expectedMagic else
	{
		throw SogError.invalidHeader("invalid magic number - expected 'SOG\\0' (53 4F 47 00)")
	}
	
	// Read header fields
	let version = data.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self) }
	let splatCount = Int(data.withUnsafeBytes { $0.load(fromByteOffset: 8, as: UInt32.self) })
	let shBandCount = Int(data.withUnsafeBytes { $0.load(fromByteOffset: 12, as: UInt32.self) })
	
	print("GaussianSplatLoader: SOG version \(version), \(splatCount) splats, SH band count \(shBandCount)")
	
	let shBandCoefficients = [1, 4, 9, 16]
	
	guard shBandCount >= 0 && shBandCount < shBandCoefficients.count else
	{
		throw SogError.unsupportedSphericalHarmonicCount("\(shBandCount) spherical harmonics shBandCount out of range, expected 0..\(shBandCoefficients.count-1))")
	}
	
	// Calculate expected data size
	let shCoefficientsPerChannel = shBandCoefficients[shBandCount] // degree 0: 1, degree 1: 4, degree 2: 9, degree 3: 16
	let sphericalHarmonicsFloats = shCoefficientsPerChannel * 3 // RGB channels
	let floatsPerSplat = 11 + sphericalHarmonicsFloats // position(3) + scale(3) + rotation(4) + opacity(1) + SH
	let expectedDataSize = 32 + (splatCount * floatsPerSplat * MemoryLayout<Float>.size)
	
	print("GaussianSplatLoader: expected \(expectedDataSize) bytes, got \(data.count) bytes")
	
	guard data.count >= expectedDataSize else
	{
		throw SogError.corruptedData("Not enough data x\(data.count) for expected x\(expectedDataSize)") 
	}
	
	// Extract interleaved float data
	var interleaved = [Float](repeating: 0, count: splatCount * floatsPerSplat)
	let dataOffset = 32
	data.withUnsafeBytes
	{
		(buffer: UnsafeRawBufferPointer) in
		let floatBuffer = buffer.baseAddress!.advanced(by: dataOffset).assumingMemoryBound(to: Float.self)
		interleaved.withUnsafeMutableBufferPointer
		{
			dest in
			dest.baseAddress!.initialize(from: floatBuffer, count: splatCount * floatsPerSplat)
		}
	}
	
	return SplatData(count: splatCount,
					 floatsPerSplat: floatsPerSplat,
					 sphericalHarmonicsFloats: sphericalHarmonicsFloats,
					 interleaved: interleaved)
}

// Parse SOG files in WebP format (ZIP archive) using the PlayCanvas spec-compliant decoder
func parseSOGWebP(url: URL) throws -> SplatData
{
	// Use the spec-compliant PlayCanvas SOG decoder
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
	interleaved.reserveCapacity(scene.count * floatsPerSplat)
	
	for i in 0..<scene.count
	{
		// Position
		let pos = scene.positions[i]
		interleaved.append(pos.x)
		interleaved.append(pos.y)
		interleaved.append(pos.z)
		
		// Scale (already exp()'d by the decoder, need to convert back to log for RealityKit's exponential activation)
		let scale = scene.scales[i]
		interleaved.append(log(scale.x))
		interleaved.append(log(scale.y))
		interleaved.append(log(scale.z))
		
		// Rotation (quaternion)
		// SOG stores as [w, x, y, z] (lane 0 = w)
		// RealityKit expects [r, x, y, z] where r = w
		let rot = scene.rotations[i]
		interleaved.append(rot[0]) // w (real part)
		interleaved.append(rot[1]) // x
		interleaved.append(rot[2]) // y
		interleaved.append(rot[3]) // z
		
		// Opacity (already in [0, 1], need to convert to logit for RealityKit's sigmoid activation)
		let opacity = scene.opacities[i]
		let clampedOpacity = min(max(opacity, 0.001), 0.999) // Avoid infinities
		let logit = log(clampedOpacity / (1.0 - clampedOpacity))
		interleaved.append(logit)
		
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
	
	return SplatData(count: scene.count,
					 floatsPerSplat: floatsPerSplat,
					 sphericalHarmonicsFloats: shFloats,
					 interleaved: interleaved)
	}
