import SwiftData
import SwiftUI

struct HistoryView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BreakSessionRecord.createdAt, order: .reverse) private var sessions: [BreakSessionRecord]
    @State private var recordToDelete: BreakSessionRecord?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            historyHeader

            ScrollView {
                VStack(alignment: .leading, spacing: MumchitTheme.Spacing.large) {
                    if sessions.isEmpty {
                        MumchitCard(backgroundColor: MumchitTheme.Palette.paperDeep) {
                            Text("아직 브레이크 기록이 없어요.\n첫 브레이크를 끝내면 여기에 나타납니다.")
                                .mumchitTextStyle(.hand)
                                .accessibilityIdentifier("history.empty")
                        }
                    } else {
                        DisclosureGroup("기록 읽는 법") {
                            Text("충동 점수는 내가 느낀 마음을 기록한 값이에요. 시작할 때 점수는 그때의 상태를 떠올려 적은 값일 수 있어요.\n\n확인 시간에는 앱 화면에 머문 구간만 포함돼요. 화면을 꺼두고 보낸 시간은 빠질 수 있어, 전체 브레이크 시간과 다를 수 있어요.")
                                .mumchitTextStyle(.body)
                                .padding(.top, MumchitTheme.Spacing.small)
                        }
                        .mumchitTextStyle(.mono)
                        .tint(MumchitTheme.Palette.ink)

                        LazyVStack(spacing: MumchitTheme.Spacing.large) {
                            ForEach(sessions) { session in
                                sessionCard(session)
                            }
                        }
                    }
                }
                .padding(MumchitTheme.Spacing.large)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.paper)
        .alert(
            "이 기록을 삭제할까요?",
            isPresented: $showsDeleteConfirmation,
            presenting: recordToDelete
        ) { record in
            Button("삭제", role: .destructive) {
                delete(record)
            }
            .accessibilityIdentifier("history.confirm-delete")
            Button("취소", role: .cancel) {
                recordToDelete = nil
            }
        } message: { _ in
            Text("이 기기에 저장된 기록을 삭제해요. 삭제한 기록은 되돌릴 수 없어요.")
        }
    }

    private var historyHeader: some View {
        HStack(spacing: MumchitTheme.Spacing.medium) {
            Text("나의 브레이크")
                .mumchitTextStyle(.appBar)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .layoutPriority(1)

            Spacer(minLength: MumchitTheme.Spacing.small)

            Button {
                appState.screen = .home
            } label: {
                Label("홈으로", systemImage: "house.fill")
                    .mumchitTextStyle(.mono)
                    .foregroundStyle(MumchitTheme.Palette.white)
                    .padding(.horizontal, MumchitTheme.Spacing.medium)
                    .frame(minHeight: MumchitTheme.Size.minimumTapTarget)
                    .background(MumchitTheme.Palette.ink)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("history.back-home")
            .accessibilityLabel("홈으로 돌아가기")
            .accessibilityHint("홈 화면으로 이동합니다")
        }
        .padding(.horizontal, MumchitTheme.Spacing.large)
        .padding(.vertical, MumchitTheme.Spacing.medium)
        .foregroundStyle(MumchitTheme.Palette.ink)
        .background(MumchitTheme.Palette.yellow)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MumchitTheme.Palette.ink)
                .frame(height: MumchitTheme.Border.standard)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }

    private func sessionCard(_ session: BreakSessionRecord) -> some View {
        MumchitCard {
            VStack(alignment: .leading, spacing: MumchitTheme.Spacing.small) {
                HStack(spacing: MumchitTheme.Spacing.small) {
                    Text(session.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                        .mumchitTextStyle(.monoTag)
                    Spacer(minLength: 0)
                    Button {
                        recordToDelete = session
                        showsDeleteConfirmation = true
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: MumchitTheme.Size.minimumTapTarget, height: MumchitTheme.Size.minimumTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("이 브레이크 기록 삭제")
                    .accessibilityIdentifier("history.delete-record")
                }
                Text(session.orderMemo ?? "주문 메모 없음")
                    .mumchitTextStyle(.button)

                reviewLine("마음", value: session.mood ?? "미기록")
                reviewLine(
                    "시작할 때 충동",
                    value: session.urgeBefore.map { "\($0)칸" } ?? "미기록"
                )
                reviewLine("마친 뒤 충동", value: session.urgeAfter.map { "\($0)칸" } ?? "미기록")
                reviewLine("계획", value: session.wasInPlan ?? "미기록")
                reviewLine("화면에서 확인", value: session.heldSeconds.map { "\($0)초" } ?? "미기록")
                if session.heldSecondsIsPartial {
                    Text("앱을 벗어난 시간은 포함하지 않은 부분 기록이에요.")
                        .mumchitTextStyle(.body)
                }

                MumchitMonoTag(
                    text: session.outcome?.label ?? "선택 미기록",
                    backgroundColor: MumchitTheme.Palette.paperDeep,
                    foregroundColor: MumchitTheme.Palette.ink
                )
                .padding(.top, 2)
            }
        }
    }

    private func reviewLine(_ label: String, value: String) -> some View {
        Text("\(label) · \(value)")
            .mumchitTextStyle(.mono)
    }

    private func delete(_ record: BreakSessionRecord) {
        modelContext.delete(record)
        do {
            try modelContext.save()
            recordToDelete = nil
            appState.showToast("기록을 삭제했어요.")
        } catch {
            modelContext.rollback()
            recordToDelete = nil
            appState.showToast("기록을 삭제하지 못했어요. 다시 시도해 주세요.")
        }
    }
}
