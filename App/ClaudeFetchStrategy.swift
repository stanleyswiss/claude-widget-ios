import Foundation
import ClaudeUsageCore

struct ClaudeFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let store = service.store
        var org = store.orgId
        if org == nil {
            guard let r = await service.jsFetch(path: ClaudeAPI.orgsPath) else { return .transient("io") }
            switch UsageHTTP.classify(status: r.status, redirectedToLogin: r.toLogin, body: r.body) {
            case .needsLogin: return .needsLogin
            case .transient(let why): return .transient(why)
            case .success:
                guard let id = OrgSelector.selectOrgId(from: Data(r.body.utf8)) else {
                    return .transient("org-unknown")
                }
                org = id; store.orgId = id
            }
        }
        guard let r = await service.jsFetch(path: ClaudeAPI.usagePath(org: org!)) else { return .transient("io") }
        switch UsageHTTP.classify(status: r.status, redirectedToLogin: r.toLogin, body: r.body) {
        case .needsLogin: return .needsLogin
        case .transient(let why): return .transient(why)
        case .success:
            do { return .success(try UsageParser.parse(Data(r.body.utf8), now: Date())) }
            catch { return .transient("parse") }
        }
    }
}
