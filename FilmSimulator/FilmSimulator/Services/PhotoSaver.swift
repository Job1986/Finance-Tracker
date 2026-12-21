import Photos

enum PhotoSaver {
    enum SaveError: LocalizedError {
        case denied
        case failed

        var errorDescription: String? {
            switch self {
            case .denied: return "ไม่ได้รับสิทธิ์บันทึกรูป — เปิดได้ที่ การตั้งค่า > Film Sim > รูปภาพ"
            case .failed: return "บันทึกรูปไม่สำเร็จ"
            }
        }
    }

    static func save(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(.failure(SaveError.denied)) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }) { success, error in
                DispatchQueue.main.async {
                    completion(success ? .success(()) : .failure(error ?? SaveError.failed))
                }
            }
        }
    }

    static func save(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            save(data) { cont.resume(with: $0) }
        }
    }
}
