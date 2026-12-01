import Foundation

/// Possible errors in an HTTP request — from the server (4xx/5xx) and the client.
enum HTTPError: LocalizedError {

    // MARK: - 4xx Client Errors
    case badRequest              // 400
    case unauthorized            // 401
    case forbidden               // 403
    case notFound                // 404
    case methodNotAllowed        // 405
    case conflict                // 409
    case unprocessableEntity     // 422
    case tooManyRequests         // 429

    // MARK: - 5xx Server Errors
    case internalServerError     // 500
    case badGateway              // 502
    case serviceUnavailable      // 503
    case gatewayTimeout          // 504

    // MARK: - Client-side Errors
    case invalidURL
    case invalidResponse
    case decodingError(Error)
    case networkError(Error)
    case unknown(statusCode: Int)

    // MARK: - Factory

    /// Maps an HTTP status code to its corresponding error.
    /// Returns `nil` for successful responses (2xx).
    static func from(statusCode: Int) -> HTTPError? {
        switch statusCode {
        case 200...299: return nil
        case 400:       return .badRequest
        case 401:       return .unauthorized
        case 403:       return .forbidden
        case 404:       return .notFound
        case 405:       return .methodNotAllowed
        case 409:       return .conflict
        case 422:       return .unprocessableEntity
        case 429:       return .tooManyRequests
        case 500:       return .internalServerError
        case 502:       return .badGateway
        case 503:       return .serviceUnavailable
        case 504:       return .gatewayTimeout
        default:        return .unknown(statusCode: statusCode)
        }
    }

    // MARK: - LocalizedError

    var errorDescription: String? {
        switch self {
        case .badRequest:              return String(localized: "Bad request (400).")
        case .unauthorized:            return String(localized: "Unauthorized (401).")
        case .forbidden:               return String(localized: "Forbidden (403).")
        case .notFound:                return String(localized: "Resource not found (404).")
        case .methodNotAllowed:        return String(localized: "Method not allowed (405).")
        case .conflict:                return String(localized: "Request conflict (409).")
        case .unprocessableEntity:     return String(localized: "Unprocessable entity (422).")
        case .tooManyRequests:         return String(localized: "Too many requests (429). Try again later.")
        case .internalServerError:     return String(localized: "Internal server error (500).")
        case .badGateway:              return String(localized: "Bad gateway (502).")
        case .serviceUnavailable:      return String(localized: "Service unavailable (503).")
        case .gatewayTimeout:          return String(localized: "Gateway timeout (504).")
        case .invalidURL:              return String(localized: "Invalid URL.")
        case .invalidResponse:         return String(localized: "Invalid server response.")
        case .decodingError(let e):    return String(localized: "Failed to decode response: \(e.localizedDescription)")
        case .networkError(let e):     return String(localized: "Network error: \(e.localizedDescription)")
        case .unknown(let code):       return String(localized: "Unknown error (HTTP \(code)).")
        }
    }
}
