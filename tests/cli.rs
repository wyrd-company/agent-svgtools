//! End-to-end CLI behavior: subcommands, flags, exit codes, artifacts.

mod common;

use common::{bin, fixture, render_reference};
use predicates::prelude::*;
use std::fmt::Write as _;
use std::fs;

#[test]
fn render_writes_png_and_reports_dimensions() {
    let dir = tempfile::tempdir().unwrap();
    let out = dir.path().join("out.png");
    bin()
        .args(["render"])
        .arg(fixture("logo.svg"))
        .arg(&out)
        .args(["--width", "256"])
        .assert()
        .success()
        .stdout(predicate::str::contains("width: 256"));
    assert!(out.exists());
}

#[test]
fn render_reports_when_svg_exceeds_the_nesting_limit() {
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("nested.svg");
    let output = dir.path().join("out.png");
    let write_nested_svg = |groups| {
        let opening_groups = "<g>".repeat(groups);
        let closing_groups = "</g>".repeat(groups);
        let svg = format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2">{opening_groups}<rect width="2" height="2"/>{closing_groups}</svg>"#
        );
        fs::write(&input, svg).unwrap();
    };

    write_nested_svg(255);
    bin()
        .arg("render")
        .arg(&input)
        .arg(&output)
        .assert()
        .success();

    write_nested_svg(256);
    bin()
        .arg("render")
        .arg(&input)
        .arg(&output)
        .assert()
        .code(1)
        .stderr(predicate::str::contains("failed to parse SVG"))
        .stderr(predicate::str::contains("nodes limit reached"));
}

#[test]
fn judge_emits_scores_and_writes_artifacts() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());
    let diff = dir.path().join("diff.png");
    let sbs = dir.path().join("sbs.png");
    let blend = dir.path().join("blend.png");

    bin()
        .arg("judge")
        .arg(&reference)
        .arg(fixture("logo.svg"))
        .arg("--diff-image")
        .arg(&diff)
        .arg("--side-by-side")
        .arg(&sbs)
        .arg("--blend")
        .arg(&blend)
        .arg("--grid")
        .assert()
        .success()
        .stdout(predicate::str::contains("combined:"));

    assert!(diff.exists() && sbs.exists() && blend.exists());
}

#[test]
fn judge_threshold_controls_exit_code() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());

    // Identical content clears any reasonable threshold.
    bin()
        .arg("judge")
        .arg(&reference)
        .arg(fixture("logo.svg"))
        .args(["--threshold", "95"])
        .assert()
        .success();

    // A candidate that genuinely differs cannot clear a perfect score, so the
    // threshold check fails with exit code 2.
    bin()
        .arg("judge")
        .arg(&reference)
        .arg(fixture("candidate.svg"))
        .args(["--threshold", "100.0"])
        .assert()
        .code(2);
}

#[test]
fn judge_foreground_reports_selected_score_scope() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());

    bin()
        .arg("judge")
        .arg(&reference)
        .arg(fixture("candidate.svg"))
        .args(["--foreground", "--format", "json"])
        .assert()
        .success()
        .stdout(predicate::str::contains("\"scope\":\"foreground\""));
}

#[test]
fn compare_foreground_reports_selected_score_scope() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());

    bin()
        .arg("compare")
        .arg(&reference)
        .arg(&reference)
        .args(["--foreground", "--format", "json"])
        .assert()
        .success()
        .stdout(predicate::str::contains("\"scope\":\"foreground\""));
}

#[test]
fn missing_input_is_usage_error_exit_1() {
    bin()
        .arg("judge")
        .arg("/nonexistent/reference.png")
        .arg(fixture("logo.svg"))
        .assert()
        .code(1)
        .stderr(predicate::str::contains("error:"));
}

#[test]
fn colors_reports_palette() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());
    bin()
        .arg("colors")
        .arg(&reference)
        .args(["--max-colors", "4"])
        .assert()
        .success()
        .stdout(predicate::str::contains("#1d4ed8").or(predicate::str::contains("1d4ed8")));
}

#[test]
fn inspect_reports_structure_palette_and_safety() {
    bin()
        .arg("inspect")
        .arg(fixture("candidate.svg"))
        .args(["--format", "json"])
        .assert()
        .success()
        .stdout(predicate::str::contains("\"authored_graphics\""))
        .stdout(predicate::str::contains("\"palette\""))
        .stdout(predicate::str::contains("\"vector_only\":true"));
}

#[test]
fn inspect_and_render_reject_unsupported_xml_without_a_report() {
    let dir = tempfile::tempdir().unwrap();
    let output = dir.path().join("out.png");
    for (name, svg) in [
        (
            "duplicate-namespace.svg",
            r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns="urn:duplicate" width="2" height="2"/>"#,
        ),
        (
            "reserved-pi.svg",
            r#"<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"><?XmL sample?></svg>"#,
        ),
        (
            "invalid-reference.svg",
            r#"<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"><text>&#xD800;</text></svg>"#,
        ),
        (
            "parameter-entity.svg",
            r#"<!DOCTYPE svg [<!ENTITY % label "sample">]><svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"><text>&label;</text></svg>"#,
        ),
    ] {
        let input = dir.path().join(name);
        fs::write(&input, svg).unwrap();
        bin()
            .arg("inspect")
            .arg(&input)
            .assert()
            .code(1)
            .stdout(predicate::str::is_empty())
            .stderr(predicate::str::contains("failed to parse SVG"));
        bin()
            .arg("render")
            .arg(&input)
            .arg(&output)
            .assert()
            .code(1)
            .stdout(predicate::str::is_empty())
            .stderr(predicate::str::contains("failed to parse SVG"));
        assert!(!output.exists());
    }
}

#[test]
fn inspect_rejects_an_element_above_the_attribute_limit() {
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("attribute-limit.svg");
    let mut svg = String::from(r#"<svg xmlns="http://www.w3.org/2000/svg"><g"#);
    for index in 0..=u16::MAX {
        write!(svg, " data-a{index}=\"\"").unwrap();
    }
    svg.push_str("/></svg>");
    fs::write(&input, svg).unwrap();

    bin()
        .arg("inspect")
        .arg(input)
        .assert()
        .code(1)
        .stdout(predicate::str::is_empty())
        .stderr(predicate::str::contains("failed to parse SVG"))
        .stderr(predicate::str::contains("too many attributes"));
}

#[test]
fn inspect_reports_embedded_raster_and_external_resources() {
    let dir = tempfile::tempdir().unwrap();
    let svg = dir.path().join("unsafe.svg");
    std::fs::write(
        &svg,
        r#"<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)">
             <image href="data:image/png;base64,AA=="/>
             <use href="https://example.invalid/icon.svg#shape"/>
             <use href="sprite.svg#shape"/>
           </svg>"#,
    )
    .unwrap();

    bin()
        .arg("inspect")
        .arg(svg)
        .args(["--format", "json"])
        .assert()
        .success()
        .stdout(predicate::str::contains("\"vector_only\":false"))
        .stdout(predicate::str::contains("\"prohibited_tags\":[\"image\"]"))
        .stdout(predicate::str::contains(
            "\"scripted_attributes\":[\"onload\"]",
        ))
        .stdout(predicate::str::contains("\"embedded_data\":true"))
        .stdout(predicate::str::contains("https://example.invalid"))
        .stdout(predicate::str::contains("sprite.svg#shape"));
}

#[test]
fn trace_to_stdout_emits_svg() {
    let dir = tempfile::tempdir().unwrap();
    let reference = render_reference(dir.path());
    bin()
        .arg("trace")
        .arg(&reference)
        .assert()
        .success()
        .stdout(predicate::str::contains("<svg"));
}

#[test]
fn skill_prints_document() {
    bin()
        .arg("skill")
        .assert()
        .success()
        .stdout(predicate::str::is_match(r"^---\r?\nname: agent-svgtools\r?\n").unwrap())
        .stdout(predicate::str::contains(
            "# Clean Raster-to-SVG Reconstruction",
        ))
        .stdout(predicate::str::contains("judge"));
}
