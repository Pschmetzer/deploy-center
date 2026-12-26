import Foundation

func suite_billing_page() {
    func m(_ v: Double, _ c: String = "USD") -> BillingPage.Money { .init(value: v, currency: c) }
    expect("money de", BillingPage.parse("177,50\u{00a0}$") == m(177.5), true)
    expect("money en", BillingPage.parse("$1,234.56") == m(1234.56), true)
    expect("money euro", BillingPage.parse("1.234,56 €") == m(1234.56, "EUR"), true)
    expect("money millions", BillingPage.parse("$1,234,567") == m(1_234_567), true)
    expect("money whole", BillingPage.parse("US$20") == m(20), true)
    expect("money overdrawn", BillingPage.parse("-$3.20") == m(0), true)
    expect("money that can mean two things", BillingPage.parse("$1,234") == nil, true)
    expect("no money", BillingPage.parse("177,50 $ von 200,00 $") == nil, true)

    let page = "Abrechnung\n177,51 $\nGuthaben\nWird für die API verbraucht\n0,00 $\n177,50 $ Aktionsguthaben verfügbar\nBetrag\n177,50 $ von 200,00 $\nLäuft ab am 8. Jan. 2027"
    expect("paid and promotional credit", BillingPage.credit(page, service: "anthropic") == m(177.5), true)
    expect("paid credit only", BillingPage.credit("Billing\n$5.00\nCredits\n$5.00\nBuy credits", service: "anthropic") == m(5), true)
    expect("two different amounts are no answer", BillingPage.credit("$177.51\nCredits\n$0.00\nInvoices", service: "anthropic") == nil, true)
    expect("a page without credit", BillingPage.credit("Sign in\nContinue with Google", service: "anthropic") == nil, true)

    let key = "sk-ant-api03-" + String(repeating: "aB3_-", count: 19)
    expect("a new key", BillingPage.newKey("Save your key\n\(key)\nCopy") == key, true)
    expect("a key of a person or a service account", ["usr", "svc"].allSatisfy { k in let n = key.replacingOccurrences(of: "api03", with: k); return BillingPage.newKey("Copy it now\n\(n)\n") == n }, true)
    expect("the list of shortened keys", BillingPage.newKey("one\nsk-ant-usr-1AB...-QAA\ntwo\nsk-ant-usr-1h7...6QAA") == nil, true)
    expect("shown twice is one key", BillingPage.newKey("\(key)\n\(key)") == key, true)
    expect("a shortened key", BillingPage.newKey("sk-ant-api03-abc...wxyz") == nil && BillingPage.newKey(key + "...") == nil, true)
    expect("two keys are no answer", BillingPage.newKey("\(key)\n\(key)x") == nil, true)
    expect("an admin key is not taken", BillingPage.newKey(key.replacingOccurrences(of: "api03", with: "admin01")) == nil, true)

    expect("label above", BillingPage.credit("Credit balance\n$12.30\nAdd credits", service: "openai") == m(12.3), true)
    expect("label in front", BillingPage.credit("Balance: $4.05", service: "dataforseo") == m(4.05), true)
    expect("a limit is no credit", BillingPage.credit("Credit limit\n$100.00\nCredits used\n$7.00", service: "openai") == nil, true)
    expect("contradicting labels", BillingPage.credit("Balance\n$1.00\nCredit balance\n$2.00", service: "openai") == nil, true)

    let billing = URL(string: "https://billing.example.com/spending/billing")!
    func at(_ s: String, _ service: String = "anthropic") -> Bool { BillingPage.matches(URL(string: s), billing, service: service) }
    expect("the billing page", at("https://billing.example.com/spending/billing?x=1"), true)
    expect("another page of it", at("https://billing.example.com/dashboard"), false)
    expect("other services may move the page", at("https://billing.example.com/dashboard", "openai"), true)
    expect("a sign-in page", at("https://billing.example.com/login", "openai"), false)
    expect("another host", at("https://billing.example.com.evil.example/spending/billing"), false)
    expect("not encrypted", at("http://billing.example.com/spending/billing"), false)

    let json = #"[{"id":"a","service":"openai","label":"OpenAI","url":"javascript:x","currency":"USD","projects":[],"hits":[],"state":"unknown"}]"#
    expect("only https billing pages", BalanceEntry.parse(Data(json.utf8))?.first.map { $0.billing == nil }, true)

    let de = Locale(identifier: "de_DE"), en = Locale(identifier: "en_US")
    func typed(_ s: String, _ l: Locale) -> String { BalanceEntry.amount(s, locale: l) ?? "nil" }
    expect("typed de: grouping", ["1.234", "1.234,56", "1.234.567", "1 234,5"].map { typed($0, de) }, ["1234", "1234.56", "1234567", "1234.5"])
    expect("typed de: decimals", ["177,53", "177.53", "1,234", "1234", " 5 "].map { typed($0, de) }, ["177.53", "177.53", "1.234", "1234", "5"])
    expect("typed en", ["1,234", "1,234.56", "1.234", "177,53", "12.50"].map { typed($0, en) }, ["1234", "1234.56", "1.234", "177.53", "12.50"])
    expect("typed: not beyond doubt", ["0.500", "1.23,4", "1.234.56", "-3", "12,", "12 $", "abc", ""].map { typed($0, de) }, Array(repeating: "nil", count: 8))
}
