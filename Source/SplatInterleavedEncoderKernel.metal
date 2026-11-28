#include <metal_stdlib>
using namespace metal;



struct SogVertexMap
{
	uint32_t floatsPerVertex;

	uint32_t positionX;
	uint32_t positionY;
	uint32_t positionZ;
	
	uint32_t scaleX;
	uint32_t scaleY;
	uint32_t scaleZ;
	
	uint32_t quaternionX;
	uint32_t quaternionY;
	uint32_t quaternionZ;
	uint32_t quaternionW;
	
	uint32_t opacity;
	uint32_t diffuseColourR;
	uint32_t diffuseColourG;
	uint32_t diffuseColourB;
};


kernel void SplatInterleavedEncoderKernel(device float* splatFloatBuffer[[buffer(0)]],
										  constant SogVertexMap& vertexMap[[buffer(1)]],
										  constant float3* positionBuffer[[buffer(2)]],
										  constant float3* scaleBuffer[[buffer(3)]],
										  constant float4* quaternionWxyzBuffer[[buffer(4)]],
										  constant float* opacityBuffer[[buffer(5)]],
										  constant float3* diffuseColourBuffer[[buffer(6)]],
										  uint splatIndex [[thread_position_in_grid]]) 
{
	uint baseFloatIndex = vertexMap.floatsPerVertex * splatIndex;
	
	// Position
	splatFloatBuffer[baseFloatIndex + vertexMap.positionX] = positionBuffer[splatIndex].x;
	splatFloatBuffer[baseFloatIndex + vertexMap.positionY] = positionBuffer[splatIndex].y;
	splatFloatBuffer[baseFloatIndex + vertexMap.positionZ] = positionBuffer[splatIndex].z;
	
	// Scale
	splatFloatBuffer[baseFloatIndex + vertexMap.scaleX] = scaleBuffer[splatIndex].x;
	splatFloatBuffer[baseFloatIndex + vertexMap.scaleY] = scaleBuffer[splatIndex].y;
	splatFloatBuffer[baseFloatIndex + vertexMap.scaleZ] = scaleBuffer[splatIndex].z;
	
	// Quaternion (W, X, Y, Z)
	float4 quat = quaternionWxyzBuffer[splatIndex];
	splatFloatBuffer[baseFloatIndex + vertexMap.quaternionW] = quat.x; // W component
	splatFloatBuffer[baseFloatIndex + vertexMap.quaternionX] = quat.y; // X component
	splatFloatBuffer[baseFloatIndex + vertexMap.quaternionY] = quat.z; // Y component
	splatFloatBuffer[baseFloatIndex + vertexMap.quaternionZ] = quat.w; // Z component
	
	// Opacity
	splatFloatBuffer[baseFloatIndex + vertexMap.opacity] = opacityBuffer[splatIndex];
	
	// Diffuse Color
	float3 colour = diffuseColourBuffer[splatIndex];
	
	//	colours come in as linear space, but current code expects gamma
	float shC0 = 0.28209479177387814;
	colour.x = (colour.x - 0.5) / shC0;
	colour.y = (colour.y - 0.5) / shC0;
	colour.z = (colour.z - 0.5) / shC0;
	
	splatFloatBuffer[baseFloatIndex + vertexMap.diffuseColourR] = colour.r;
	splatFloatBuffer[baseFloatIndex + vertexMap.diffuseColourG] = colour.g;
	splatFloatBuffer[baseFloatIndex + vertexMap.diffuseColourB] = colour.b;
	
}

