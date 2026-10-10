public struct SplatData : Sendable
{
	public var count: Int
	public var floatsPerSplat: Int
	public var sphericalHarmonicsFloats: Int
	public var interleaved: [Float]
}

