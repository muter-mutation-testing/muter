# Mutation Operators
Muter uses **mutation operators** to generate mutants in your source code. This is the list of currently available mutation operators.

## Negate Conditionals
The negate conditionals operator will invert conditional operators in your code based on this table:

Original Operator | Negated Operator
------------------|-----------------
`==`|`!=`
`!=`|`==`
`>=`|`<`
`<=`|`>`
`>`|`<=`
`<`|`>=`

The purpose of this operator is to highlight how your tests respond to changes in branching logic. A well-engineered test suite will be able to fail clearly in response to code taking a different branch than it expected.

With the [index store](../README.md#type-information), a comparison of one of your types changes only to an operator that the type has. A type can define `<` without conforming to `Comparable`, and then it has no `>=`: such a mutant does not compile, and all mutants build together. The operator skips a comparison only when the index proves this: Muter knows all the supertypes of the type, from all the files of the project, and no operator of the project can apply. Without an index, or when the index cannot tell, for example for an operator or a protocol of a package, every comparison changes.

### Mutating an equality check
```swift
if myValue == 50 {
    // something happens here
}
```

becomes

```swift
if myValue != 50 {
    // something happens here
}
```

## Change Logical Connector
The change logical connector operator will change conditional operators in your code based on this table:

Original Operator | Changed Operator
------------------|-----------------
`&&`|`\|\|`
`\|\|`|`&&`

The purpose of this operator is to highlight how your tests respond to changes in logic. A well-engineered test suite will be able to fail clearly in response to different logical constraints.

### Mutating a Logical AND
```swift
func isValidPassword(_ text: String, _ repeatedText: String) -> Bool {
    let meetsMinimumLength = text.count >= 8
    let passwordsMatch = repeatedText == text
    return meetsMinimumLength && passwordsMatch
}
```

becomes

```swift
func isValidPassword(_ text: String, _ repeatedText: String) -> Bool {
    let meetsMinimumLength = text.count >= 8
    let passwordsMatch = repeatedText == text
    return meetsMinimumLength || passwordsMatch
}
```

## Remove Side Effects 
The Remove Side Effects operator will remove code it determines is causing a side effect. It will determine your code is causing a side effect based on a few rules:

* A line contains a function call which is explicitly discarding a return result
* A line contains a function call and doesn't save the result of the function call into a named variable or constant (i.e. a line implicitly discards a return result or doesn't produce one)
* A line does not contain a call to `print`, `exit`, `fatalError`, `abort`, or any function listed in `muter.conf.yml` under the `excludeCalls` key.

The purpose of this operator is to highlight how your tests respond to the absence of expected side effects.

### With type information

When Muter has an [index store](../README.md#type-information), it matches a call by the function that the call calls, not by the text of the line:

* `printer.send(job)` and `document.exitFullScreen()` are removed. Without the index, their text contains `print` and `exit`, so they stay.
* A call to a free function named `print`, `exit`, `fatalError`, `preconditionFailure` or `abort` stays. A method with such a name, such as `document.print()`, is removed.
* A call to a function that returns `Never` stays. Without it, a `guard` body falls through, which does not compile.
* A call on a `DispatchSemaphore`, `NSLock`, `NSRecursiveLock`, `NSCondition`, `NSConditionLock` or `NSLocking` value stays, wherever the value comes from. Without the index, Muter finds only the properties that the same file creates, and it still does with the index.
* A name in `excludeCalls` matches the name of the called function, so `log` does not match `catalog()`. A name with a `.`, such as `Logger.log`, matches the text of the call.
* These rules apply to each call in the line. `consume(log())` stays when `log` is in `excludeCalls`, and `queue.async { semaphore.signal() }` stays.

When the index has no symbol for a call, the text rules apply.

### Mutating an explicitly discarded return result

```swift
func initialize() {
    _ = self.view
    view.results = self.results
}
```

becomes

```swift
func initialize() {
    view.results = self.results
}
```


### Mutating a void function call

```swift
func update(email: String, for userId: String) {
    var userRecord = record(for: userId)
    userRecord.email = email
    database.persist(userRecord)
}
```

becomes

```swift
func update(email: String, for userId: String) {
    var userRecord = record(for: userId)
    userRecord.email = email
}
```

## Swap Ternary

The Swap Ternary operator will swap ternary operators in your code based on this table:

| Original Operator                             | Changed Operator                              |
| --------------------------------------------- | --------------------------------------------- |
| `<condition> ? <expression1> : <expression2>` | `<condition> ? <expression2> : <expression1>` |

The purpose of this operator is to highlight how your tests respond to changes in logic. A well-engineered test suite will be able to fail clearly in response to different logical constraints.

## Conditional Boundary Replacement

The Conditional Boundary Replacement operator will move the boundary of comparisons in your code based on this table:

| Original Operator | Changed Operator |
| ----------------- | ---------------- |
| `<`               | `<=`             |
| `<=`              | `<`              |
| `>`               | `>=`             |
| `>=`              | `>`              |

The purpose of this operator is to find off-by-one mistakes in conditions. Tests that never check the case where both values are equal do not notice the change. The negate conditionals operator changes `>` to `<=`, so it does not find these gaps.

This operator uses the [type information](../README.md#type-information) of the index store, so that every mutant compiles. It changes a comparison only when the type also has the new operator:

- a type of the system, such as `Int`, `Double`, `String` or `Date`, a tuple, or a generic `T: Comparable`
- a type of your project that conforms to `Comparable`, or that defines the new operator

It does not change the comparisons of a package, whose types the index does not show. Without an index, for example with `--skip-coverage`, this operator changes nothing.

### Mutating a boundary

```swift
if count > 10 {
    // something happens here
}
```

becomes

```swift
if count >= 10 {
    // something happens here
}
```

## Arithmetic Operator Replacement

The Arithmetic Operator Replacement operator will change arithmetic operators in your code based on this table:

| Original Operator | Changed Operator |
| ----------------- | ---------------- |
| `+` and `+=`      | `-` and `-=`     |
| `-` and `-=`      | `+` and `+=`     |
| `*` and `*=`      | `/` and `/=`     |
| `/` and `/=`      | `*` and `*=`     |

The purpose of this operator is to find calculations that your tests do not check.

All mutants build together, so a mutant that does not compile stops the whole run. This operator uses the [type information](../README.md#type-information) of the index store to prevent that:

- It changes an operator only when it is the arithmetic of a number type, such as `Int`, `UInt8`, `Double`, `CGFloat` or `Decimal`, or of a generic number such as `T: BinaryInteger`, and when the type also has the new operator. It does not change `String` concatenation, `Date + TimeInterval`, or your own operators.
- For an integer type, one operand must be a value that is known only at run time: a parameter, `self`, or a property or function of your project. The compiler rejects an overflow or a division by zero that it can compute at build time, such as `10 - 20` for `UInt8`, even in a mutant that never runs. So Muter does not change `base + 20` when `base` is a local constant, or `value * 0`, because `value / 0` does not compile.
- Without an index, for example with `--skip-coverage`, this operator changes nothing.

### Mutating a calculation

```swift
func total(price: Int, shipping: Int) -> Int {
    price + shipping
}
```

becomes

```swift
func total(price: Int, shipping: Int) -> Int {
    price - shipping
}
```
