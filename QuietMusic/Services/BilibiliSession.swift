import Combine
import Foundation
import WebKit

@MainActor
final class BilibiliSession: ObservableObject {
    @Published private(set) var isLoggedIn = false

    private var cookieStore: WKHTTPCookieStore {
        WKWebsiteDataStore.default().httpCookieStore
    }

    func refreshLoginState() async {
        let cookies = await allCookies()
        isLoggedIn = cookies.contains { cookie in
            cookie.name == "SESSDATA"
                && isBilibiliCookie(cookie)
                && (cookie.expiresDate == nil || cookie.expiresDate! > .now)
        }
    }

    func cookieHeader() async -> String? {
        guard isLoggedIn else { return nil }
        let cookies = await allCookies().filter { cookie in
            isBilibiliCookie(cookie)
                && (cookie.expiresDate == nil || cookie.expiresDate! > .now)
        }
        guard !cookies.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
    }

    func logout() async {
        let cookies = await allCookies().filter(isBilibiliCookie)
        for cookie in cookies {
            await delete(cookie)
        }
        isLoggedIn = false
    }

    private func isBilibiliCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased()
        return domain == "bilibili.com" || domain.hasSuffix(".bilibili.com")
    }

    private func allCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            cookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private func delete(_ cookie: HTTPCookie) async {
        await withCheckedContinuation { continuation in
            cookieStore.delete(cookie) {
                continuation.resume(returning: Void())
            }
        }
    }
}
