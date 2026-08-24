//! Recursive disk-usage scan, returning a bounded tree for the treemap view.

use std::path::Path;

use crate::json::Json;

pub struct DuNode {
    pub name: String,
    pub path: String,
    pub size: u64,
    pub is_dir: bool,
    pub children: Vec<DuNode>,
}

const MAX_DEPTH: usize = 8;
const MAX_CHILDREN_PER_DIR: usize = 100;
const MAX_NODES: usize = 20_000;

pub fn scan(root: &Path) -> (DuNode, u64, u64) {
    let mut node_count = 0usize;
    let node = scan_dir(root, 0, &mut node_count);
    let total = node.size;
    let items = count_items(root);
    (node, total, items)
}

fn scan_dir(dir: &Path, depth: usize, node_count: &mut usize) -> DuNode {
    let mut children: Vec<DuNode> = Vec::new();
    let mut size = 0u64;
    let mut files: Vec<DuNode> = Vec::new();
    let mut dirs: Vec<DuNode> = Vec::new();

    if let Ok(rd) = std::fs::read_dir(dir) {
        for item in rd.flatten() {
            let path = item.path();
            let meta = match std::fs::symlink_metadata(&path) {
                Ok(m) => m,
                Err(_) => continue,
            };
            let is_symlink = meta.file_type().is_symlink();
            if is_symlink {
                size += meta.len();
                files.push(DuNode {
                    name: item.file_name().to_string_lossy().into_owned(),
                    path: path.to_string_lossy().into_owned(),
                    size: meta.len(),
                    is_dir: false,
                    children: Vec::new(),
                });
                continue;
            }
            if meta.is_dir() {
                if depth < MAX_DEPTH && *node_count < MAX_NODES {
                    *node_count += 1;
                    let child = scan_dir(&path, depth + 1, node_count);
                    size += child.size;
                    dirs.push(child);
                } else {
                    let s = tree_size(&path);
                    size += s;
                    dirs.push(DuNode {
                        name: item.file_name().to_string_lossy().into_owned(),
                        path: path.to_string_lossy().into_owned(),
                        size: s,
                        is_dir: true,
                        children: Vec::new(),
                    });
                }
            } else {
                size += meta.len();
                files.push(DuNode {
                    name: item.file_name().to_string_lossy().into_owned(),
                    path: path.to_string_lossy().into_owned(),
                    size: meta.len(),
                    is_dir: false,
                    children: Vec::new(),
                });
            }
        }
    }

    // Sort: dirs first, then size desc.
    dirs.sort_by(|a, b| b.size.cmp(&a.size));
    files.sort_by(|a, b| b.size.cmp(&a.size));
    children.extend(dirs);
    children.extend(files);

    // Cap children; fold the rest into an "other" node.
    if children.len() > MAX_CHILDREN_PER_DIR {
        let rest: Vec<DuNode> = children.split_off(MAX_CHILDREN_PER_DIR);
        let rest_size: u64 = rest.iter().map(|c| c.size).sum();
        if rest_size > 0 {
            children.push(DuNode {
                name: format!("{} more…", rest.len()),
                path: dir.to_string_lossy().into_owned(),
                size: rest_size,
                is_dir: false,
                children: Vec::new(),
            });
        }
    }

    let name = dir
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| dir.to_string_lossy().into_owned());
    DuNode {
        name,
        path: dir.to_string_lossy().into_owned(),
        size,
        is_dir: true,
        children,
    }
}

fn tree_size(p: &Path) -> u64 {
    let meta = match std::fs::symlink_metadata(p) {
        Ok(m) => m,
        Err(_) => return 0,
    };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return meta.len();
    }
    let mut total = 0u64;
    if let Ok(rd) = std::fs::read_dir(p) {
        for item in rd.flatten() {
            total += tree_size(&item.path());
        }
    }
    total
}

fn count_items(p: &Path) -> u64 {
    let meta = match std::fs::symlink_metadata(p) {
        Ok(m) => m,
        Err(_) => return 1,
    };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return 1;
    }
    let mut count = 1u64;
    if let Ok(rd) = std::fs::read_dir(p) {
        for item in rd.flatten() {
            count += count_items(&item.path());
        }
    }
    count
}

pub fn node_to_json(node: &DuNode) -> Json {
    let mut fields: Vec<(String, Json)> = vec![
        ("name".to_string(), Json::from(node.name.clone())),
        ("path".to_string(), Json::from(node.path.clone())),
        ("size".to_string(), Json::from(node.size)),
        ("isDir".to_string(), Json::from(node.is_dir)),
    ];
    if !node.children.is_empty() {
        let children: Vec<Json> = node.children.iter().map(node_to_json).collect();
        fields.push(("children".to_string(), Json::Arr(children)));
    }
    Json::Obj(fields)
}


