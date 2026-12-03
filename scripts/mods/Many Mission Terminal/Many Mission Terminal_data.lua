local mod = get_mod("Many Mission Terminal")

return {
	name = mod:localize("mod_name"),
	description = mod:localize("mod_description"),
	is_togglable = true,
	options = {
		widgets = {
			{
				setting_id = "group_board",
				type = "group",
				sub_widgets = {
					{
						setting_id = "show_all_missions",
						type = "checkbox",
						default_value = true,
					},
					{
						setting_id = "use_archive",
						type = "checkbox",
						default_value = true,
					},
					{
						setting_id = "notify_skips",
						type = "checkbox",
						default_value = true,
					},
				},
			},
			{
				setting_id = "group_region",
				type = "group",
				sub_widgets = {
					{
						setting_id = "region_in_notice",
						type = "checkbox",
						default_value = true,
					},
					{
						setting_id = "region_rotation",
						type = "checkbox",
						default_value = false,
					},
					{
						setting_id = "region_max_ping",
						type = "numeric",
						default_value = 190,
						range = { 50, 450 },
						decimals_number = 0,
						step_size_value = 10,
					},
					{
						setting_id = "region_dwell",
						type = "numeric",
						default_value = 8,
						range = { 3, 120 },
						decimals_number = 0,
						step_size_value = 1,
					},
					{
						setting_id = "region_hold",
						type = "checkbox",
						default_value = true,
					},
				},
			},
			{
				setting_id = "debug_logging",
				type = "checkbox",
				default_value = false,
			},
		},
	},
}
