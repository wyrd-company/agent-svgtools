//! End-to-end: render a logo, trace it back to SVG, and judge the trace against
//! the original raster — asserting the round trip clears a quality floor.

mod common;

use agent_svgtools::tracing::{trace, Coloring, TraceOptions};
use common::{bin, render_reference};
use image::{Rgba, RgbaImage};
use serde_json::Value;

#[test]
fn trace_then_judge_clears_quality_floor() {
    let dir = tempfile::tempdir().unwrap();

    // 1. A reference raster (rendered from the logo fixture).
    let reference = render_reference(dir.path());

    // 2. Trace it back into a starting-point SVG.
    let traced = dir.path().join("traced.svg");
    bin()
        .arg("trace")
        .arg(&reference)
        .arg(&traced)
        .assert()
        .success();
    assert!(traced.exists());

    // 3. Judge the traced SVG against the original raster.
    let out = bin()
        .arg("judge")
        .arg(&reference)
        .arg(&traced)
        .args(["--format", "json"])
        .assert()
        .success()
        .get_output()
        .stdout
        .clone();
    let report: Value = serde_json::from_str(&String::from_utf8(out).unwrap()).unwrap();

    // A faithful trace of a flat-color logo should reproduce it well.
    let combined = report["scores"]["combined"].as_f64().unwrap();
    assert!(
        combined >= 80.0,
        "trace->judge combined score {combined} fell below the 80.0 floor"
    );
}

#[test]
fn trace_summary_counts_emitted_paths_and_fills() {
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("shapes.png");
    let image = RgbaImage::from_fn(64, 64, |x, y| {
        if (20..28).contains(&x) && (20..28).contains(&y) {
            Rgba([40, 80, 160, 255])
        } else if ((8..40).contains(&x) && (8..40).contains(&y))
            || ((48..56).contains(&x) && (48..56).contains(&y))
        {
            Rgba([220, 40, 20, 255])
        } else {
            Rgba([0, 0, 0, 0])
        }
    });
    image.save(&source).unwrap();

    for (layer, curve) in [("stacked", "spline"), ("cutout", "pixel")] {
        let output = bin()
            .arg("trace")
            .arg(&source)
            .args(["--layer", layer, "--curve", curve, "--format", "json"])
            .assert()
            .success();
        let output = output.get_output();
        let summary: Value = serde_json::from_slice(&output.stderr).unwrap();
        let svg = std::str::from_utf8(&output.stdout).unwrap();
        let doc = roxmltree::Document::parse(svg).unwrap();
        let paths: Vec<_> = doc
            .descendants()
            .filter(|node| node.has_tag_name(("http://www.w3.org/2000/svg", "path")))
            .collect();
        let fills: std::collections::HashSet<_> = paths
            .iter()
            .map(|path| path.attribute("fill").unwrap())
            .collect();

        assert_eq!(summary["width"], 64);
        assert_eq!(summary["height"], 64);
        assert_eq!(summary["path_count"], paths.len());
        assert_eq!(summary["color_count"], fills.len());
        assert_eq!(fills.len(), 2);
    }
}

#[test]
fn trace_fully_transparent_image_emits_empty_svg() {
    let dir = tempfile::tempdir().unwrap();
    let source = dir.path().join("transparent.png");
    RgbaImage::from_pixel(16, 8, Rgba([40, 80, 160, 0]))
        .save(&source)
        .unwrap();

    for layer in ["stacked", "cutout"] {
        let output = bin()
            .arg("trace")
            .arg(&source)
            .args(["--layer", layer, "--format", "json"])
            .assert()
            .success();
        let output = output.get_output();
        let summary: Value = serde_json::from_slice(&output.stderr).unwrap();
        let svg = std::str::from_utf8(&output.stdout).unwrap();
        let doc = roxmltree::Document::parse(svg).unwrap();

        assert_eq!(doc.root_element().attribute("width"), Some("16"));
        assert_eq!(doc.root_element().attribute("height"), Some("8"));
        assert!(!doc.descendants().any(|node| node.has_tag_name("path")));
        assert_eq!(summary["path_count"], 0);
        assert_eq!(summary["color_count"], 0);
    }
}

#[test]
fn trace_with_unset_path_precision_keeps_fractional_coordinates() {
    let image = RgbaImage::from_fn(64, 64, |x, y| {
        if (x as i32 - 32).pow(2) + (y as i32 - 32).pow(2) < 20_i32.pow(2) {
            Rgba([220, 40, 20, 255])
        } else {
            Rgba([0, 0, 0, 0])
        }
    });
    let max_decimal_places = |options| {
        let result = trace(&image, &options).unwrap();
        let svg = roxmltree::Document::parse(&result.svg).unwrap();
        svg.descendants()
            .filter_map(|node| node.attribute("d"))
            .flat_map(|path| {
                path.match_indices('.')
                    .map(move |(index, _)| &path[index + 1..])
            })
            .map(|digits| digits.bytes().take_while(u8::is_ascii_digit).count())
            .max()
            .unwrap_or_default()
    };

    assert_eq!(max_decimal_places(TraceOptions::default()), 2);
    assert!(
        max_decimal_places(TraceOptions {
            path_precision: None,
            ..TraceOptions::default()
        }) > 2
    );
}

#[test]
fn trace_binary_uses_legacy_red_channel_threshold() {
    let options = TraceOptions {
        coloring: Coloring::Binary,
        ..TraceOptions::default()
    };
    let bright_red = RgbaImage::from_pixel(32, 32, Rgba([200, 0, 0, 255]));
    let dim_red = RgbaImage::from_pixel(32, 32, Rgba([100, 255, 255, 255]));

    assert_eq!(trace(&bright_red, &options).unwrap().summary.path_count, 0);
    assert_eq!(trace(&dim_red, &options).unwrap().summary.path_count, 1);
}
