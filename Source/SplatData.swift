import Foundation
extension UInt32 
{
	/// Returns the 4 bytes of this value.
	/// - Parameter bigEndian: `true` for most-significant byte first (network order),
	///   `false` for least-significant byte first.
	func bytes(bigEndian: Bool = true) -> [UInt8] {
		let value = bigEndian ? self.bigEndian : self.littleEndian
		return withUnsafeBytes(of: value) { Array($0) }
	}
	
	/// Big-endian bytes, e.g. 0x12345678 -> [0x12, 0x34, 0x56, 0x78]
	var bytes: [UInt8] { bytes(bigEndian: true) }
}

struct SogHeader
{
	var magic : UInt32
	var version : UInt32
	var splatCount : UInt32
	var shBandCount : UInt32
	static var headerSize : Int	{	32	}	//	uint32 * 4

	init(from data:Data) throws
	{
		// Parse header for binary format
		guard data.count >= Self.headerSize else
		{
			throw SogError.invalidHeader("file too small - need at least 32 bytes for header")
		}
		
		//	read data into struct
		self = data.withUnsafeBytes { $0.load(as: SogHeader.self) }
		
		//	check magic
		try ValidateMagic()
	}
	
	var sphericalHarmonicFloatsPerVertex : Int
	{
		get throws
		{
			print("GaussianSplatLoader: SOG version \(version), \(splatCount) splats, SH band count \(shBandCount)")
			
			let shBandCoefficients = [1, 4, 9, 16]
			
			guard shBandCount >= 0 && shBandCount < shBandCoefficients.count else
			{
				throw SogError.unsupportedSphericalHarmonicCount("\(shBandCount) spherical harmonics shBandCount out of range, expected 0..\(shBandCoefficients.count-1))")
			}
			
			// Calculate expected data size
			let shCoefficientsPerChannel = shBandCoefficients[Int(shBandCount)] // degree 0: 1, degree 1: 4, degree 2: 9, degree 3: 16
			let sphericalHarmonicsFloats = shCoefficientsPerChannel * 3 // RGB channels
			return sphericalHarmonicsFloats
		}
	}
	
	func ValidateMagic() throws
	{
		let expectedMagic = Data([0x53, 0x4F, 0x47, 0x00]) // "SOG\0"
		
		// Debug: print actual bytes
		let magicHex = magic.bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
		let magicString = String(data: Data(magic.bytes), encoding: .utf8) ?? "(non-UTF8)"
		print("GaussianSplatLoader: Magic bytes: \(magicHex) (\(magicString))")
		
		guard Data(magic.bytes) == expectedMagic else
		{
			throw SogError.invalidHeader("invalid magic number - expected 'SOG\\0' (53 4F 47 00)")
		}
	}
	
}

public struct SplatData : Sendable
{
	public static var fixedFloatsPerSplat : Int
	{
		3 + 3 + 4 + 1
	}
	public var count: Int						{	interleaved.count / floatsPerSplat	}
	public var floatsPerSplat: Int				{	Self.fixedFloatsPerSplat + sphericalHarmonicsFloats	}
	public var sphericalHarmonicsFloats: Int
	
	//	fixed layout
	//	- pos3
	//	- scale3
	//	- rotation4
	//	- opacity1
	//	- spherical harmonic floats X
	public var interleaved: [Float]
	public var opacityIsLogit : Bool
	public var scaleisLogarithmic : Bool
	public var diffuseColourGammaSpace : Bool
}

