/*
	Add this to info.plist
 

<key>UTImportedTypeDeclarations</key>
	<array>
		<dict>
			<key>UTTypeIdentifier</key>
			<string>com.playcanvas.sog</string>
			<key>UTTypeDescription</key>
			<string>Spatially Ordered Gaussians</string>
			<key>UTTypeConformsTo</key>
			<array>
			<string>public.data</string>
			<string>public.3d-content</string>
			</array>
			<key>UTTypeTagSpecification</key>
			<dict>
				<key>public.filename-extension</key>
				<array>
				<string>sog</string>
				</array>
			</dict>
		</dict>
	</array>
*/
import UniformTypeIdentifiers
import SwiftUI


public extension UTType 
{
	static let sog = UTType("com.playcanvas.sog")!
}

public struct SogFile : Transferable 
{
	public let data: Data
	
	public static var transferRepresentation: some TransferRepresentation 
	{
		DataRepresentation(exportedContentType: .sog) { $0.data }
	}
	
	
	public init(data: Data) 
	{
		self.data = data
	}
}
