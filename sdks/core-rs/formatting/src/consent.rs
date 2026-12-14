//! The consent text: the messages a shopper reads and agrees to before a
//! session. The session records which text that was by its hash, so every host
//! shows the wording unchanged.

use crate::Catalog;

/// The messages that make up the text: the checkbox, how to withdraw, and the
/// terms.
const MESSAGES: [&str; 3] = [
    "sessionIntro.consentLegal",
    "sessionIntro.withdrawalDisclosureBody",
    "sessionIntro.legalFooter",
];

/// The published hash of each shipped language's text.
const HASHES: [(&str, &str); 2] = [
    (
        "de",
        "42af97b8131816651249b2b9f4bf720e15da23bea5d3aacd20b683a3b5f6d114",
    ),
    (
        "en",
        "c4f4376f305d6deb4e118a554f1e309724183e9af77e957c483d7c9bc2e6534d",
    ),
];

/// Whether the message `key` is part of the consent text.
pub(crate) fn contains(key: &str) -> bool {
    MESSAGES.contains(&key)
}

impl Catalog {
    /// The hash that names the consent text this catalog shows, as the API's
    /// `consentHash`.
    pub fn consent_hash(&self) -> &'static str {
        HASHES
            .iter()
            .find(|(language, _)| *language == self.catalog_locale())
            .map(|(_, hash)| *hash)
            .expect("every shipped language has a consent text")
    }
}

#[cfg(test)]
mod tests {
    use serde::Deserialize;

    use super::*;
    use crate::{MarkupKind, MessagePart};

    #[derive(Deserialize)]
    struct Published {
        hash: String,
        language: String,
        checkbox: String,
        withdrawal: String,
        terms: String,
    }

    /// The message as the published texts write it, with links in Markdown.
    fn markdown(catalog: &Catalog, key: &str) -> String {
        let message = catalog.format_to_parts(key, &[]).expect("the message");
        let mut link = None;
        message
            .parts
            .into_iter()
            .map(|part| match part {
                MessagePart::Text { value } => value,
                MessagePart::Markup {
                    kind: MarkupKind::Open,
                    mut options,
                    ..
                } => {
                    link = options.pop().map(|href| href.value);
                    "[".to_owned()
                }
                MessagePart::Markup {
                    kind: MarkupKind::Close,
                    ..
                } => format!("]({})", link.take().expect("an open link")),
                other => panic!("the consent text has no {other:?}"),
            })
            .collect()
    }

    #[test]
    fn every_language_shows_the_text_its_hash_names() {
        let published: Vec<Published> = serde_json::from_str(include_str!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../api/consents.json"
        )))
        .unwrap();
        for language in Catalog::locales() {
            let catalog = Catalog::shipped(language).unwrap();
            let text = published
                .iter()
                .find(|text| text.hash == catalog.consent_hash())
                .expect("the hash is published");
            assert_eq!(text.language, language);
            assert_eq!(
                MESSAGES.map(|key| markdown(&catalog, key)),
                [&text.checkbox, &text.withdrawal, &text.terms].map(String::clone)
            );
        }
    }

    #[test]
    fn an_unshipped_language_shows_the_english_text() {
        let french = Catalog::for_locale("fr", true).unwrap();
        let english = Catalog::shipped("en").unwrap();
        assert_eq!(french.consent_hash(), english.consent_hash());
    }

    #[test]
    fn a_host_cannot_replace_the_text() {
        let catalog = Catalog::shipped("en").unwrap();
        for key in MESSAGES {
            assert!(catalog.compile_override(key, "Sure!").is_err(), "{key}");
        }
        assert!(
            catalog
                .compile_override("sessionIntro.primaryCtaPhoto", "Pick a photo")
                .is_ok()
        );
    }
}
