//! Datos de Claude Code a partir de sus registros locales. Los usan quantumd (módulos
//! «claude-usage» y «agenthq») y quantum-helper (una sola lectura, o residente sin daemon).

pub mod agenthq;
pub mod claude_usage;
