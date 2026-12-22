#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
#[error("{0}")]
pub struct InstallError(String);

impl InstallError {
    pub fn new(what: impl Into<String>) -> Self {
        Self(what.into())
    }
}
