use agent_svgtools::render::{rasterize, RenderOptions};
use image::Rgba;

#[test]
fn current_color_inherits_from_the_parent() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <g color="#123456">
            <rect color="currentColor" fill="currentColor" width="16" height="16"/>
        </g>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert_eq!(*image.get_pixel(8, 8), Rgba([18, 52, 86, 255]));
}

#[test]
fn flood_filter_uses_current_color() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <defs>
            <filter id="f" x="0%" y="0%" width="100%" height="100%" color="#123456">
                <feFlood flood-color="currentColor"/>
            </filter>
        </defs>
        <rect width="16" height="16" filter="url(#f)"/>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert_eq!(*image.get_pixel(8, 8), Rgba([18, 52, 86, 255]));
}

#[test]
fn empty_group_does_not_expand_the_filter_bounds() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <defs>
            <filter id="f" x="0" y="0" width="1" height="1">
                <feFlood flood-color="#123456"/>
            </filter>
        </defs>
        <g filter="url(#f)">
            <rect x="8" y="8" width="8" height="8"/>
            <g/>
        </g>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert_eq!(*image.get_pixel(2, 2), Rgba([0, 0, 0, 0]));
    assert_eq!(*image.get_pixel(10, 10), Rgba([18, 52, 86, 255]));
}

#[test]
fn self_referencing_mask_ignores_the_recursive_reference() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <defs>
            <mask id="mask">
                <rect width="8" height="16" fill="white" mask="url(#mask)"/>
            </mask>
        </defs>
        <rect width="16" height="16" fill="#123456" mask="url(#mask)"/>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert_eq!(*image.get_pixel(2, 2), Rgba([18, 52, 86, 255]));
    assert_eq!(*image.get_pixel(10, 10), Rgba([0, 0, 0, 0]));
}

#[test]
fn fractional_pattern_tiles_keep_their_period() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="48" height="16">
        <defs>
            <pattern id="stripe" width="3.5" height="16" patternUnits="userSpaceOnUse">
                <path d="M0 0H1.75V16H0Z" fill="#123456"/>
            </pattern>
        </defs>
        <rect width="48" height="16" fill="url(#stripe)"/>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert!(image.get_pixel(0, 8).0[3] > 200);
    assert!(image.get_pixel(2, 8).0[3] < 50);
    for x in 7..image.width() {
        // Two 3.5px tiles repeat on an integer pixel boundary.
        assert_eq!(image.get_pixel(x, 8), image.get_pixel(x % 7, 8));
    }
}

#[test]
fn style_rules_after_an_xml_comment_are_applied() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
        <style>.tile { fill: red } <!-- a comment --> .tile { fill: #123456 }</style>
        <rect class="tile" width="16" height="16"/>
    </svg>"##;

    let image = rasterize(svg, &RenderOptions::default()).unwrap();
    assert_eq!(*image.get_pixel(8, 8), Rgba([18, 52, 86, 255]));
}
