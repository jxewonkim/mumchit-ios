import FamilyControls
import SwiftUI
import UIKit

struct ProtectionSetupView: View {
    @Environment(ScreenTimeProtectionStore.self) private var protectionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var draftSelection = FamilyActivitySelection()
    @State private var showsActivityPicker = false
    @State private var showsClearConfirmation = false
    @State private var didLoadDraft = false

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.large) {
                    intro
                    authorizationContent
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paperDeep)
        .familyActivityPicker(
            isPresented: $showsActivityPicker,
            selection: $draftSelection
        )
        .confirmationDialog(
            "보호 대상 선택을 지울까요?",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("선택 지우기", role: .destructive) {
                protectionStore.clearSelection()
                draftSelection = FamilyActivitySelection()
            }
            Button("그대로 두기", role: .cancel) {}
        } message: {
            Text("다음 브레이크부터 보호 설정을 적용하지 않아요.")
        }
        .task {
            protectionStore.refreshAuthorizationStatus()
            guard !didLoadDraft else { return }
            draftSelection = protectionStore.selection
            didLoadDraft = true
        }
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: MumchitTheme.Spacing.medium) {
            Text("보호 설정")
                .mumchitTextStyle(.appBar)
                .accessibilityIdentifier("protection.setup.title")
            Spacer()
            Button("닫기") {
                dismiss()
            }
            .buttonStyle(.plain)
            .mumchitTextStyle(.button)
            .frame(minWidth: 52, minHeight: MumchitTheme.Size.minimumTapTarget)
        }
        .padding(.horizontal, MumchitTheme.Spacing.large)
        .padding(.vertical, MumchitTheme.Spacing.small)
        .background(MumchitTheme.Palette.yellow)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MumchitTheme.Palette.ink)
                .frame(height: MumchitTheme.Border.standard)
        }
    }

    private var intro: some View {
        MumchitCard(backgroundColor: MumchitTheme.Palette.paper) {
            VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                MumchitMonoTag(
                    text: "증권 앱 실행 차단",
                    backgroundColor: MumchitTheme.Palette.lime
                )
                Text("증권 앱으로 바로 돌아가지 않도록")
                    .mumchitTextStyle(.formTitle)
                Text("브레이크를 시작하면 선택한 항목을 가려요. 앱 안에서 시간이 끝나거나 직접 종료하면 보호를 해제해요.")
                    .mumchitTextStyle(.body)
                Text("화면을 꺼두거나 다른 앱으로 이동했다면, 시간이 끝난 뒤 멈칫멈칫을 다시 열어 보호를 해제해 주세요.")
                    .mumchitTextStyle(.body)
                    .accessibilityIdentifier("protection.return-to-release")
                Text("보호할 앱·카테고리·웹사이트는 Apple 선택기에서 고르며, 이름이나 사용 내역은 수집하지 않아요.")
                    .mumchitTextStyle(.body)
            }
        }
    }

    @ViewBuilder
    private var authorizationContent: some View {
        switch protectionStore.authorizationState {
        case .notDetermined:
            statusCard(
                title: "보호 기능 연결 전",
                detail: "선택 기능이에요. 연결하지 않아도 90초 브레이크와 기록은 계속 쓸 수 있어요.",
                color: MumchitTheme.Palette.yellow
            )

            Button(protectionStore.isRequestingAuthorization ? "연결 확인 중…" : "Screen Time 연결하기") {
                requestAuthorizationAndOpenPicker()
            }
            .buttonStyle(.mumchitPrimary)
            .disabled(protectionStore.isRequestingAuthorization)

        case .denied:
            statusCard(
                title: "Screen Time 권한 필요",
                detail: "권한이 없어 보호 설정을 적용할 수 없어요. 브레이크는 그대로 사용할 수 있어요.",
                color: MumchitTheme.Palette.coral
            )

            Button("iPhone 설정 열기") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            }
            .buttonStyle(.mumchitDefault)

            Button("다시 연결 시도") {
                requestAuthorizationAndOpenPicker()
            }
            .buttonStyle(.mumchitPrimary)

        case .approved:
            approvedContent
        }

        if let errorMessage = protectionStore.errorMessage {
            Text(errorMessage)
                .mumchitTextStyle(.body)
                .padding(MumchitTheme.Spacing.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MumchitTheme.Palette.coral.opacity(0.24))
                .overlay {
                    Rectangle().stroke(MumchitTheme.Palette.ink, lineWidth: 2)
                }
                .accessibilityLabel("보호 설정 안내. \(errorMessage)")
        }
    }

    private var approvedContent: some View {
        VStack(alignment: .leading, spacing: MumchitTheme.Spacing.large) {
            statusCard(
                title: protectionStore.selectedTargetCount > 0
                    ? "보호 준비됨"
                    : "보호할 항목 미선택",
                detail: protectionStore.selectedTargetCount > 0
                    ? "현재 \(protectionStore.selectedTargetCount)개 항목이 저장되었어요."
                    : "브레이크 동안 보호할 항목을 골라 주세요.",
                color: protectionStore.selectedTargetCount > 0
                    ? MumchitTheme.Palette.lime
                    : MumchitTheme.Palette.yellow
            )

            Button(protectionStore.selectedTargetCount > 0 ? "보호 항목 다시 고르기" : "보호할 항목 고르기") {
                draftSelection = protectionStore.selection
                showsActivityPicker = true
            }
            .buttonStyle(.mumchitPrimary)

            if draftTargetCount > 0, draftSelection != protectionStore.selection {
                Button("선택 \(draftTargetCount)개 저장하기") {
                    protectionStore.updateSelection(draftSelection)
                }
                .buttonStyle(.mumchitDefault)
            }

            if protectionStore.selectedTargetCount > 0 {
                Button("보호 대상 선택 지우기") {
                    showsClearConfirmation = true
                }
                .buttonStyle(.mumchitDanger)
            }
        }
    }

    private func statusCard(title: String, detail: String, color: Color) -> some View {
        MumchitCard(backgroundColor: color) {
            VStack(alignment: .leading, spacing: MumchitTheme.Spacing.xSmall) {
                Text(title)
                    .mumchitTextStyle(.button)
                Text(detail)
                    .mumchitTextStyle(.body)
            }
        }
    }

    private var draftTargetCount: Int {
        draftSelection.applicationTokens.count
            + draftSelection.categoryTokens.count
            + draftSelection.webDomainTokens.count
    }

    private func requestAuthorizationAndOpenPicker() {
        Task {
            if await protectionStore.requestAuthorization() {
                draftSelection = protectionStore.selection
                showsActivityPicker = true
            }
        }
    }
}
