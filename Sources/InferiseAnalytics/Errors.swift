//
//  Errors.swift
//
//
//  Created by Brandon Sneed on 10/20/22.
//

import Foundation

public indirect enum AnalyticsError: Error {
    case storageUnableToCreate(String)
    case storageUnableToWrite(String)
    case storageUnableToRename(String)
    case storageUnableToOpen(String)
    case storageUnableToClose(String)
    case storageInvalid(String)
    case storageUnknown(Error)

    case networkUnexpectedHTTPCode(URL?, Int)
    case networkServerLimited(URL?, Int)
    case networkServerRejected(URL?, Int)
    case networkUnknown(URL?, Error)
    case networkInvalidData

    case jsonUnableToSerialize(Error)
    case jsonUnableToDeserialize(Error)
    case jsonUnknown(Error)

    case pluginError(Error)

    case enrichmentError(String)

    case settingsFail(Self)
    case batchUploadFail(Self)
}

extension Analytics {
    /// Tries to convert known error types to AnalyticsError.
    static func translate(error: Error) -> Error {
        if let streamError = error as? OutputFileStream.OutputStreamError {
            switch streamError {
            case .invalidPath(let path):
                return AnalyticsError.storageInvalid(path)
            case .unableToCreate(let path):
                return AnalyticsError.storageUnableToCreate(path)
            case .unableToOpen(let path):
                return AnalyticsError.storageUnableToOpen(path)
            case .unableToWrite(let path):
                return AnalyticsError.storageUnableToWrite(path)
            case .unableToClose(let path):
                return AnalyticsError.storageUnableToClose(path)
            }
        }

        if let jsonError = error as? JSON.JSONError {
            switch jsonError {
            case .incorrectType:
                return AnalyticsError.jsonUnableToDeserialize(jsonError)
            case .nonJSONType:
                return AnalyticsError.jsonUnableToDeserialize(jsonError)
            case .unknown:
                return AnalyticsError.jsonUnknown(jsonError)
            }
        }
        return error
    }

    /// Reports an internal error to the user-defined error handler.
    public func reportInternalError(_ error: Error, fatal: Bool = false) {
        let translatedError = Self.translate(error: error)
        configuration.values.errorHandler?(translatedError)
        Self.inferiseLog(message: "An internal error occurred: \(translatedError)", kind: .error)
        if fatal {
            exceptionFailure("A critical error occurred: \(translatedError)")
        }
    }

    /// Reports an internal error when no ``Analytics`` instance is available.
    static public func reportInternalError(_ error: Error, fatal: Bool = false) {
        // we don't have an instance of analytics to call to get our error handler,
        // but we can at least report the message to the console.
        let translatedError = Self.translate(error: error)
        Self.inferiseLog(message: "An internal error occurred: \(translatedError)", kind: .error)
        if fatal {
            exceptionFailure("A critical error occurred: \(translatedError)")
        }
    }
}
