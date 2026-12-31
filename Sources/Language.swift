import Foundation

func PF(_ zh: String, _ en: String) -> String {
  UserDefaults.standard.string(forKey: "language") == "en" ? en : zh
}
