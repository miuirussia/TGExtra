import UIKit

open class ViewController: UIViewController {
    public func push(_ controller: ViewController) {
        navigationController?.pushViewController(controller, animated: false)
    }
}
