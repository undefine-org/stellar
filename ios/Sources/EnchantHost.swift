import Foundation

final class EnchantHost {
    static let shared = EnchantHost()
    private var booted = false

    func bootIfNeeded() {
        guard !booted else { return }
        #if ENCHANT_NATIVE_IOS
        guard let url = Bundle.main.url(forResource: "loomux", withExtension: "ecimg"),
              let data = try? Data(contentsOf: url) else {
            print("[EnchantHost] loomux.ecimg not found in bundle")
            return
        }
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? ""
        let ok: Int32 = docsDir.withCString { dirPtr in
            data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return enchant_ios_boot_ecimg(dirPtr, base, data.count)
            }
        }
        booted = (ok == 1)
        print("[EnchantHost] native boot=\(booted) bytes=\(data.count)")
        #else
        // In-WebView enchant_browser.wasm + loomux.ecimg handles on-device eval.
        booted = false
        #endif
    }

    var isReady: Bool {
        #if ENCHANT_NATIVE_IOS
        return enchant_ios_is_ready() == 1
        #else
        return false
        #endif
    }

    func evalLocal(_ code: String) -> String {
        #if ENCHANT_NATIVE_IOS
        guard isReady else { return "error: enchant runtime not ready" }
        return code.withCString { cstr in
            guard let outPtr = enchant_ios_eval(cstr) else { return "error: nil result" }
            defer { enchant_ios_free_str(outPtr) }
            return String(cString: outPtr)
        }
        #else
        return "error: using WASM runtime"
        #endif
    }
}
