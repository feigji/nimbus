import SwiftUI

struct AboutView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 76, height: 76)
                        .shadow(color: Palette.rgba(37, 99, 235).opacity(0.45), radius: 16, y: 6)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 38))
                        .foregroundColor(.white)
                }
                .padding(.top, 30)
                Text("Nimbus")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 12)
                Text("版本 0.3.0 · Nimbus for 百度网盘（macOS）")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 5)

                VStack(spacing: 0) {
                    KVRow(key: "这是什么", value: "百度网盘的轻量桌面端：浏览、转存、分享、传输，只做网盘的事，做到小巧顺手")
                    KVRow(key: "发动机", value: "百度官方 bdpan CLI 3.9.0 + 自研全盘 API + pcs-transfer 传输引擎")
                    HStack {
                        Text("GitHub")
                            .font(.system(size: 13.5))
                            .foregroundColor(state.pal.muted)
                        Spacer()
                        Button {
                            state.openURL("https://github.com/feigji/nimbus")
                        } label: {
                            Text("github.com/feigji/nimbus")
                                .font(.system(size: 13.5))
                                .foregroundColor(state.pal.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 9)
                    KVRow(key: "出品", value: "念念 × 拜怡晨")
                }
                .cardStyle(state.pal, padding: 20)
                .frame(maxWidth: 640)
                .padding(.top, 22)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }
}
