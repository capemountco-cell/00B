import XCTest
@testable import BenterCore

final class UnzipTests: XCTestCase {
    /// Made with a standard zip tool: a folder, a long deflated file, a short deflated file and a stored file.
    static let archive = Data(base64Encoded: "UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAAEAAAAZGlyL1BLAwQUAAAACAAqtI1dsHuQ/qkGAADhGQAACwAAAGRpci9iaWcudHh0Xdg7joStEYXhnFVYE09AUVwXYOnPLNn734vPaWmktzqkGyiuzwf0359//vPf//37X/3nt7f4S8XPb7Txlxo/v7PlXyp/fl+bf6mpnLutv+T6+R2r7b/k/vnN3Q6CzNcuouzZHsLcaNERKFsEIo3ZYiDUPC0Ssc5oMRFMyYVgqdo3om39f9it1eIiXCr8Q7jT2+gIF6ONQLiVbQzEe7uN5CDONibjaYwX4k2V34j3lP8g3lL8i3i3jcexXC07wo3TMhDu3pYD4ZYmNTlxo+VEuPtaLoTb0XJzOBXvIF7o/8t4u+VDvL3b7Jy922YgXo42B+KF/k/2r82JcC/bXAy32twId7RKD2dP/1+EOyr/EE7p1RFO+Vcgnupbo8ZbiXhqz5qIp12xEE69WRvh1Nt1EE6jsS7CabTWq6O5O8JptHcgnGZjD8TTbO1EPM3mnoin2d4L8bQa9ma82/ZBPK2mfdk9xXuId9vpCKe1esiJ1vIpoGQ7hZRoh6horxyqor10yIr22qEr2ouHsGivHsqivXwpi/b6JS2y4JIWWXFJi/6mLJLmkhZJdEmLpLqkRdEpi5y7lMUMUhYp+SiLEH2URcY+yiKCX5GlvQJLe3Ql2iMrvT2qon+pisjtVOUpTVUUOjpZUdui05V0jll7F73I4iCk5fMdoC2SuNMWfwk6cfGnIKiLvwURZQYjyIu/BlF8cY4ijHoSJMYfhCjG6JsZRCZcB5VZLkJmtJBj0Jnpjxqh0VaIQWm0V2IUalyE1mi3xaA2V2lqo90ag9xoO8egN9dFCI5AiKQ4EiOS5IiUyC9zIomOUIqkOuEcZEesRdKd7R8Ij2CMpDzpdpAe0RqT+KiKWfDRAE7qI7tjkh/hHpP+HOcgQMd1UKDPDyToU6QY5ErfV9hVFFIdqzCkNBly1xYdcucXJfLwLFLkAVz7a4gXMfIkrHLQcbuKRz4pESRP9aZIXgybJHm5bJrkBbWJkpfcJktelJswucTXgSc2bfLC30UnDeApPKnlhz55ex365A146JO36KFP3sSHPnmbn3L0cRH6ZCoOgfqcLQmUubkEShkufTJYl0CZtEugjN4lUGrFLUcgx6BPhvXSJ9N76ZNxvvTJfD/6ZOBf8UnpwpPS1EmNeMRJg/fKSUhp2uTypMn1U6ZPAyiTmjg6ZVInRo/azdGLTDpK93Ic0tm7UyadvTthGi5BmDQdoxMmTdjot8zo6HRJUz6iuOQLQ4FJPQnCpIU1osCkM3+U25brIEy+dQRh8rUjyp1LXQnC5ItHECbfPEaBSUUGYfLdY1AmXT4GYdJmHqNcvjRegzBdFyFMy0EIk1AZo5yTNI/jC6aRhEl0jSRM4RyE6foWRpi2fyBMInQkYRKyI8uJyTkok6soMGkAkzCJ+jEJkz4GYxKm4xyESR+UMQnT5wfC9ClSYHKl+ztsgcl1FJiUpkvu2qJL7vwiTB6eRZg8gCu/hngRJk/CKicntWsVmZyDMnmqF2XyYliUyctlUyYvqE2ZvOQ2afKi3LTJJb4OTmMTJy/8XXTypbzwpJZv+uTttemTN+ChT96ihz55Ex/65G1+ysnJReiTqTgEypgcAmVuTrmyKU2fDNYhUCbtEiijdwmUWnHLwUkxLn0yrLdc3DSPlz4Z50ufzPctdzfnKD4pXXhq41EnNeIRJw3eK6cmpWmTy5Mm1f8okxvwyvVNTXzl/uYc96ub7+sKl70cmUI/lEuc0uUS5xLlfejoB8KkCcu+yoxmp0vpGMUl5ygw+VGIMGlhZRSYun4oNzrVEeWhyEUIkxZ4RrnRqStBmLRJMgjTdB0FJhchTMvtoEx+riJMft8a5Uan8RqE6fPCRZj8xDUIk9+4RjkyPf3wBVMOwuRnrkGY/M41CJMfupIwbf9AmERoJmESspnl0OQc9fkos8CkAUzCJOozCZM+BpmE6TgHYdIHJSdh+vxAmFxkFphU6cyvsLPA5DoKTErTJXdt0iV3fhImD88kTB7A1b+GeBEmT8IqJye1axWZnIMyfd4zy0u12rHKo5KWy6JMXlCLMnnJLdLkRblpk0rsr4NTbuLkhb+LThrAXXjyQ2t5XXIR+uQNuOmTt+imT97Emz55m59yclKRQ59MxSFQxuQQKHNzypVOafpksA6BMmmHQBm9Q6DcinJw8isyfTKst9zoNI+XPgnnvPRJfOctNzrnKD4pXXhSurxlK02cNHi3nJpaPtqk8o80qf5HmdyAV+5yauIrdznnWF/dfF+XuXzlyORWlMuc0uUuN9v/AVBLAwQUAAAACAAqtI1dgIj55QoAAAARAAAACQAAAHNtYWxsLnR4dMtIzcnJV8hAkABQSwMEFAAAAAAAKrSNXawku+AMAAAADAAAAAcAAAByYXcudHh0c3RvcmVkIGFzIGlzUEsBAhQDFAAAAAAAAAAhAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAIABAAAAAGRpci9QSwECFAMUAAAACAAqtI1dsHuQ/qkGAADhGQAACwAAAAAAAAAAAAAAgAEiAAAAZGlyL2JpZy50eHRQSwECFAMUAAAACAAqtI1dgIj55QoAAAARAAAACQAAAAAAAAAAAAAAgAH0BgAAc21hbGwudHh0UEsBAhQDFAAAAAAAKrSNXawku+AMAAAADAAAAAcAAAAAAAAAAAAAAIABJQcAAHJhdy50eHRQSwUGAAAAAAQABADXAAAAVgcAAAAA")!

    func testReadsDeflatedAndStoredEntries() throws {
        XCTAssertTrue(Zip.isZip(Self.archive))
        let files = try Zip.files(in: Self.archive)
        XCTAssertEqual(files.map(\.name), ["dir/big.txt", "small.txt", "raw.txt"])
        var big = ""
        for i in 0..<400 { big += "\(i),\"HORSE \(i % 7)\",\(i * i % 97)\n" }
        XCTAssertEqual(String(decoding: files[0].contents, as: UTF8.self), big)
        XCTAssertEqual(String(decoding: files[1].contents, as: UTF8.self), "hello hello hello")
        XCTAssertEqual(String(decoding: files[2].contents, as: UTF8.self), "stored as is")
    }

    func testRejectsDamagedArchives() {
        XCTAssertFalse(Zip.isZip(Data("AQU,20261213".utf8)))
        XCTAssertThrowsError(try Zip.files(in: Data("not a zip at all, just text".utf8)))
        XCTAssertThrowsError(try Zip.files(in: Self.archive.prefix(Self.archive.count / 2)))
        var broken = [UInt8](Self.archive)
        // Flip bytes inside the first file's compressed data.
        for i in 200..<215 { broken[i] ^= 0xFF }
        XCTAssertThrowsError(try Zip.files(in: Data(broken)))
        // One changed byte in a stored file is caught by the checksum.
        var flipped = [UInt8](stored("a.txt", Data("abcdef".utf8)))
        flipped[30 + 5 + 2] ^= 0x01
        XCTAssertThrowsError(try Zip.files(in: Data(flipped)))
        XCTAssertEqual(Zip.crc32(Array("123456789".utf8)), 0xCBF4_3926)
    }

    /// A zip holding one stored file.
    func stored(_ name: String, _ body: Data) -> Data {
        var out: [UInt8] = []
        func put(_ v: Int, _ n: Int) { for k in 0..<n { out.append(UInt8((v >> (8 * k)) & 0xFF)) } }
        let n = Array(name.utf8)
        let crc = Zip.crc32([UInt8](body))
        // Local header: signature, version, flags, method, time+date, crc, sizes, name and extra lengths.
        put(0x0403_4B50, 4); put(20, 2); put(0, 2); put(0, 2); put(0, 4); put(crc, 4)
        put(body.count, 4); put(body.count, 4); put(n.count, 2); put(0, 2)
        out += n
        out += [UInt8](body)
        let directory = out.count
        put(0x0201_4B50, 4); put(20, 2); put(20, 2); put(0, 2); put(0, 2); put(0, 4); put(crc, 4)
        put(body.count, 4); put(body.count, 4); put(n.count, 2); put(0, 2); put(0, 2); put(0, 2); put(0, 2)
        put(0, 4); put(0, 4)
        out += n
        let size = out.count - directory
        put(0x0605_4B50, 4); put(0, 2); put(0, 2); put(1, 2); put(1, 2); put(size, 4); put(directory, 4); put(0, 2)
        return Data(out)
    }

    func testBrisnetCardLoadsStraightFromTheZip() throws {
        let text = [BrisnetTests.horse(race: 1, post: 1, name: "Alpha"), BrisnetTests.horse(race: 1, post: 2, name: "Bravo")].joined(separator: "\r\n")
        let card = try BrisnetFile.parse(stored("AQU1213.DRF", Data(text.utf8)))
        XCTAssertEqual(card.races.count, 1)
        XCTAssertEqual(card.races[0].runners.map(\.name), ["Alpha", "Bravo"])
        XCTAssertThrowsError(try BrisnetFile.parse(stored("readme.txt", Data("nothing useful".utf8))))
    }
}
