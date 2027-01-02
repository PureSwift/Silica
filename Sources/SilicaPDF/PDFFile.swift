//
//  PDFFile.swift
//  SilicaPDF
//
//  Created by Alsey Coleman Miller on 1/2/27.
//  Copyright © 2027 PureSwift. All rights reserved.
//

#if canImport(FoundationEssentials) || canImport(Foundation)
#if !canImport(Darwin) && canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Silica

public extension PDFRenderer {

    /// A PDF at a file URL, `size` points a page, written when it is finished.
    convenience init(pdf url: URL, size: Size) {
        self.init(size: size) { try Data($0).write(to: url) }
    }
}
#endif
