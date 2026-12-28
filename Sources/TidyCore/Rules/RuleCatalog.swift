import Foundation

/// The rules, made from the blueprint and the apps installed on this Mac.
public enum RuleCatalog {
    public static let all: [any JunkRule] = rules(env: .live)

    public static func rules(env: TidyEnvironment, blueprint: Blueprint = .bundled) -> [any JunkRule] {
        (blueprint.entries(installed: Blueprint.installedApps(env: env))
            + blueprint.discovered(env: env)).map(rule)
    }

    static func rule(_ entry: Blueprint.Entry) -> any JunkRule {
        let large = entry.large ?? false
        var rule = PathRule(
            id: entry.id, category: entry.category, title: entry.name, tier: large ? .review : .safe,
            explanation: Explanation(
                what: "Temporary copies an app or tool keeps to work faster.".tr,
                ifDeleted: large ? "It downloads or builds them again when needed. That can take a while.".tr
                    : "The app makes them again. Your files, settings and logins are not touched.".tr,
                recreation: large ? .onNextUse : .automatically),
            patterns: entry.patterns)
        rule.owners = entry.processes
        rule.allowsPersonalFolder = false
        return rule
    }
}
