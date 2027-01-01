import Testing
@testable import Denylist

struct DomainNormalizationTests {
    @Test(arguments: [
        ("example.com", "example.com"),
        ("  EXAMPLE.com  ", "example.com"),
        ("https://Example.com/path?x=1#frag", "example.com"),
        ("http://sub.example.com", "sub.example.com"),
        ("*.example.com", "example.com"),
        (".example.com", "example.com"),
        ("example.com:8080", "example.com"),
        ("zip", "zip"), // a bare TLD is a valid denylist entry
    ])
    func cleansInput(input: String, expected: String) throws {
        #expect(try NextDNSClient.normalize(input) == expected)
    }

    @Test(arguments: ["", "   ", "http://", "exa_mple.com", "example..com", "example.com.", "ex ample.com", "exämple.com"])
    func rejectsInvalidInput(input: String) {
        #expect(throws: NextDNSError.self) {
            try NextDNSClient.normalize(input)
        }
    }
}

struct ParseDomainsTests {
    @Test func splitsOnCommasSemicolonsSpacesAndNewlines() throws {
        let result = try DenylistViewModel.parseDomains("a.com, b.com; c.com\nd.com  e.com")
        #expect(result == ["a.com", "b.com", "c.com", "d.com", "e.com"])
    }

    @Test func removesDuplicatesAfterNormalizing() throws {
        let result = try DenylistViewModel.parseDomains("A.com, https://a.com/x, *.a.com, b.com")
        #expect(result == ["a.com", "b.com"])
    }

    @Test func emptyInputGivesNoDomains() throws {
        #expect(try DenylistViewModel.parseDomains("  \n , ; ").isEmpty)
    }

    @Test func invalidTokenIsReportedByName() {
        do {
            _ = try DenylistViewModel.parseDomains("ok.com, bad_domain.com")
            Issue.record("Expected an invalid-token error")
        } catch let DenylistViewModel.InputError.invalidToken(token) {
            #expect(token == "bad_domain.com")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
