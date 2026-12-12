import Foundation

/// 经过源码研究整理的 34 项配置基准。
/// 32 项预期开启，2 项为反向禁用开关，预期关闭。
public enum ConfigurationBaseline {
    public struct Item: Sendable, Equatable {
        public let key: String
        public let expectedValue: Bool

        public init(key: String, expectedValue: Bool) {
            self.key = key
            self.expectedValue = expectedValue
        }
    }

    public static let items: [Item] = [
        .init(key: "ios_liquid_glass_enable", expectedValue: true),
        .init(key: "ios_applet_liquid_glass_adapter", expectedValue: true),
        .init(key: "ios_base_vc_liquid_glass_adapter_enable", expectedValue: true),
        .init(key: "ios_bcim_duo_glass_enable", expectedValue: true),
        .init(key: "ios_board_profile_liquid_glass_adapter_0730", expectedValue: true),
        .init(key: "ios_cmt_feedback_panel_duo_liquid_glass_enable", expectedValue: true),
        .init(key: "ios_comment_at_vc_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_con_profile_private_notes_liquid_glass_adapter", expectedValue: true),
        .init(key: "ios_dots_liquid_glass_enabled", expectedValue: true),
        .init(key: "ios_follow_requests_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_hybrid_liquid_glass_adapt_enable", expectedValue: true),
        .init(key: "ios_im_duo_glass_viewport_reentrancy_fix", expectedValue: true),
        .init(key: "ios_im_duo_input_glass_enable", expectedValue: true),
        .init(key: "ios_interact_follow_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_like_and_collect_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_live_enable_liquid_glass_opt", expectedValue: true),
        .init(key: "ios_live_liquid_glass_adapt_enable", expectedValue: true),
        .init(key: "ios_live_push_bottom_glass_duo", expectedValue: true),
        .init(key: "ios_live_vod_slide_liquid_glass_opt", expectedValue: true),
        .init(key: "ios_message_box_comment_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_note_duo_layout_v2_enable", expectedValue: true),
        .init(key: "ios_note_duo_toolbar_background_layout_fix_enable", expectedValue: true),
        .init(key: "ios_note_duo_toolbar_share_capsule_enable", expectedValue: true),
        .init(key: "ios_note_liquid_glass_adapter_enable", expectedValue: true),
        .init(key: "ios_relation_following_batch_manage_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_relation_vc_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_social_liquid_glass_fix_create_group_uiswitch_size", expectedValue: true),
        .init(key: "ios_social_liquid_glass_fix_transparent_keyboard", expectedValue: true),
        .init(key: "ios_tabbar_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_vf_duo_glass_background_style_enable", expectedValue: true),
        .init(key: "ios_vf_duo_glass_cancel_exit_fix_enable", expectedValue: true),
        .init(key: "ios_xyqrcode_adapt_liquid_glass", expectedValue: true),
        .init(key: "ios_message_center_disable_liquid_glass", expectedValue: false),
        .init(key: "ios_social_liquid_glass_disable_glass_navbar_button", expectedValue: false)
    ]

    public static var enabledCount: Int { items.filter(\.expectedValue).count }
    public static var disabledCount: Int { items.count - enabledCount }
}
