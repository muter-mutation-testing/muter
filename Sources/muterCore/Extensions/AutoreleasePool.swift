#if !canImport(ObjectiveC)
/// Systems without Objective-C have no autorelease pools, so the body runs on its own.
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    try body()
}
#endif
