#include <layout/layout.h>
#include <buffer/buffer.h>
#include <selection/selection.h>

static CGRect const kViewport = CGRectMake(0, 0, 200, 300);

static std::string long_lines (size_t count)
{
	std::string res;
	for(size_t i = 0; i < count; ++i)
		res += "Lorem ipsum dolor sit amet, consectetur adipisicing elit, sed do eiusmod tempor incididunt ut labore.\n";
	return res;
}

static bool damage_covers (std::vector<CGRect> damage, CGFloat minY, CGFloat maxY)
{
	std::sort(damage.begin(), damage.end(), [](CGRect const& lhs, CGRect const& rhs){ return CGRectGetMinY(lhs) < CGRectGetMinY(rhs); });
	for(auto const& rect : damage)
	{
		if(CGRectGetMinY(rect) <= minY)
			minY = std::max(minY, CGRectGetMaxY(rect));
	}
	return maxY <= minY;
}

void test_scrolling_to_unwrapped_rows_damages_text_below ()
{
	ng::buffer_t buffer;
	buffer.insert(0, long_lines(200));
	ng::layout_t layout(buffer, parse_theme(bundles::item_ptr()), "Menlo", 12, true);
	layout.set_viewport_size(kViewport.size);
	layout.prepare_to_draw(kViewport, ng::ranges_t(0));

	CGFloat const oldHeight = layout.height();
	CGRect const visible    = CGRectMake(0, oldHeight - 300, 200, 300);
	auto const damage       = layout.prepare_to_draw(visible, ng::ranges_t(0));

	OAK_ASSERT_LT(oldHeight, layout.height());
	OAK_ASSERT(damage_covers(damage, CGRectGetMaxY(visible), layout.height()));

	// Layout is now settled so drawing must not move anything
	OAK_ASSERT(layout.prepare_to_draw(visible, ng::ranges_t(0)).empty());
	OAK_ASSERT(!layout.has_damage());
}

void test_layout_outside_refresh_cycle_is_recorded ()
{
	ng::buffer_t buffer;
	buffer.insert(0, long_lines(50));
	ng::layout_t layout(buffer, parse_theme(bundles::item_ptr()), "Menlo", 12, true);
	layout.set_viewport_size(kViewport.size);
	layout.prepare_to_draw(kViewport, ng::ranges_t(0));
	OAK_ASSERT(!layout.has_damage());

	layout.rect_at_index(buffer.begin(40));
	OAK_ASSERT(layout.has_damage());
}
