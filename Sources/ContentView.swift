import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var bleManager: BLEManager

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text("接続状態")) {
                    HStack {
                        Text("BikeKeyGuard")
                        Spacer()
                        Text(bleManager.connectionStatusText)
                            .foregroundStyle(bleManager.isConnected ? .green : .secondary)
                    }
                    HStack {
                        Text("Bluetooth")
                        Spacer()
                        Text(bleManager.bluetoothStatusText)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(header: Text("鍵の状態")) {
                    Text(keyStateText)
                        .font(.headline)
                }

                Section(header: Text("月曜レポート")) {
                    Text(bleManager.lastReportText ?? "まだ受信していません")
                }

                Section(header: Text("注意")) {
                    Text("このアプリをスワイプで強制終了すると、次に手動で開くまで自動再接続と通知が止まります（iOSの仕様）。閉じるときはホーム画面に戻るだけにしてください。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("BikeKeyGuard")
        }
    }

    private var keyStateText: String {
        switch bleManager.keyInserted {
        case .some(true):
            return "鍵が挿さっています"
        case .some(false):
            return "鍵は抜けています"
        case .none:
            return "不明（未接続）"
        }
    }
}
