import Metal
import simd



struct MetalError : LocalizedError
{
	var errorDescription: String?	{	description	}
	let description : String
	
	init(_ description: String) 
	{
		self.description = description
	}
}


public struct SogVertexMap : Sendable
{
	public var floatsPerVertex : UInt32 = 11 + 3	//	+ spherical harmonics
	
	//	float indexes
	//	initialised to default in Sog
	public var positionX : UInt32 = 0
	public var positionY : UInt32 = 1
	public var positionZ : UInt32 = 2
	public var scaleX : UInt32 = 3
	public var scaleY : UInt32 = 4
	public var scaleZ : UInt32 = 5
	public var quaternionX : UInt32 = 7
	public var quaternionY : UInt32 = 8
	public var quaternionZ : UInt32 = 9
	public var quaternionW : UInt32 = 6
	public var opacity : UInt32 = 10
	public var diffuseColourR : UInt32 = 11
	public var diffuseColourG : UInt32 = 12
	public var diffuseColourB : UInt32 = 13
}





struct SplatInterleavedEncoderKernel
{
	static let kernelName = "SplatInterleavedEncoderKernel"
	var kernelBuffer_splatInterleavedFloatBuffer = 0
	var kernelBuffer_splatVertexMap = 1
	var kernelBuffer_positionBuffer = 2
	var kernelBuffer_scaleBuffer = 3
	var kernelBuffer_quaternionWxyzBuffer = 4
	var kernelBuffer_opacityBuffer = 5
	var kernelBuffer_diffuseColourBuffer = 6
	
	var commandQueue : MTLCommandQueue
	var pipelineState : MTLComputePipelineState
	
	
	init(device:MTLDevice,metalLibraryBundle:Bundle) throws
	{
		//	run depth + colour through shader and read back data
		let shaderLibrary = try device.makeDefaultLibrary(bundle:metalLibraryBundle)
		
		let kernelFunction = shaderLibrary.makeFunction(name: Self.kernelName)
		guard let kernelFunction else
		{
			throw MetalError("Missing kernel function \(Self.kernelName)")
		}
		
		pipelineState = try device.makeComputePipelineState(function: kernelFunction)
		guard let commandQueue = device.makeCommandQueue() else
		{
			throw MetalError("Failed to create command queue")
		}
		self.commandQueue = commandQueue
		
	}
	
	
	//	todo: turn this into a decoder for the raw SOG image data
	func Interleave(positions:[simd_float3],scales:[simd_float3],quaternionWxyzs:[simd_float4],diffuseColours:[simd_float3],opacitys:[Float],vertexMap:SogVertexMap) throws -> [Float]
	{
		let device = self.commandQueue.device
		
		guard let commandBuffer = commandQueue.makeCommandBuffer() else
		{
			throw MetalError("Failed to create command buffer")
		}
		guard let commandEncoder = commandBuffer.makeComputeCommandEncoder() else
		{
			throw MetalError("Failed to create command encoder")
		}
		
		let splatCount = positions.count
		
		//	create input buffers
		guard let bufferPositions = device.makeBuffer(bytes: positions, length: MemoryLayout<simd_float3>.stride * positions.count, options: [.storageModeShared]) else
		{
			throw MetalError("Failed to create positions buffer")
		}
		
		guard let bufferScales = device.makeBuffer(bytes: scales, length: MemoryLayout<simd_float3>.stride * scales.count, options: [.storageModeShared]) else
		{
			throw MetalError("Failed to create scales buffer")
		}
		
		guard let bufferQuaternions = device.makeBuffer(bytes: quaternionWxyzs, length: MemoryLayout<simd_float4>.stride * quaternionWxyzs.count, options: [.storageModeShared]) else
		{
			throw MetalError("Failed to create quaternions buffer")
		}
		
		guard let bufferOpacitys = device.makeBuffer(bytes: opacitys, length: MemoryLayout<Float>.stride * opacitys.count, options: [.storageModeShared]) else
		{
			throw MetalError("Failed to create opacitys buffer")
		}
		
		guard let bufferDiffuseColours = device.makeBuffer(bytes: diffuseColours, length: MemoryLayout<simd_float3>.stride * diffuseColours.count, options: [.storageModeShared]) else
		{
			throw MetalError("Failed to create diffuse colours buffer")
		}
		
		//	write directly to a float array
		var outputBufferArray = [Float](repeating:0,count:splatCount * Int(vertexMap.floatsPerVertex) )
		let outputBufferArraySize = MemoryLayout<Float>.stride * outputBufferArray.count
		outputBufferArray.withUnsafeMutableBufferPointer 
		{ 
			pointer in
			let pointerRaw = pointer.baseAddress!
			let bufferOutput = device.makeBuffer(bytesNoCopy: pointerRaw, length: outputBufferArraySize, options: [.storageModeShared])!
			
			var vertexMap = vertexMap
			
			commandEncoder.setComputePipelineState(pipelineState)
			commandEncoder.setBuffer(bufferOutput, offset:0, index: kernelBuffer_splatInterleavedFloatBuffer)
			commandEncoder.setBytes(&vertexMap, length: MemoryLayout<SogVertexMap>.stride, index: kernelBuffer_splatVertexMap)
			commandEncoder.setBuffer(bufferPositions, offset: 0, index: kernelBuffer_positionBuffer)
			commandEncoder.setBuffer(bufferScales, offset: 0, index: kernelBuffer_scaleBuffer)
			commandEncoder.setBuffer(bufferQuaternions, offset: 0, index: kernelBuffer_quaternionWxyzBuffer)
			commandEncoder.setBuffer(bufferOpacitys, offset: 0, index: kernelBuffer_opacityBuffer)
			commandEncoder.setBuffer(bufferDiffuseColours, offset: 0, index: kernelBuffer_diffuseColourBuffer)
			
			let gridSize = MTLSizeMake(splatCount, 1, 1);
			var threadgroupSize = MTLSizeMake(splatCount, 1, 1);
			threadgroupSize.width = min( threadgroupSize.width, pipelineState.maxTotalThreadsPerThreadgroup )
			commandEncoder.dispatchThreads(gridSize, threadsPerThreadgroup: threadgroupSize)
			
			commandEncoder.endEncoding()
			commandBuffer.commit()
			commandBuffer.waitUntilCompleted()
			
			//	copy the results back from the Metal buffer to our array
			let contents = bufferOutput.contents()
			memcpy(pointerRaw, contents, outputBufferArraySize)
		}
		
		return outputBufferArray
	}
}
