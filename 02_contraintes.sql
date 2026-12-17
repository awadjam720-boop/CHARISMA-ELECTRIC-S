ALTER TABLE utilisateur
    ADD CONSTRAINT ck_utilisateur_role CHECK (role IN ('administrateur', 'comptable', 'commercial'));

ALTER TABLE taux_tva
    ADD CONSTRAINT ck_taux_tva_taux CHECK (taux >= 0 AND taux <= 100);

ALTER TABLE entreprise
    ADD CONSTRAINT uq_entreprise_niu  UNIQUE (niu),
    ADD CONSTRAINT uq_entreprise_rccm UNIQUE (rccm);

ALTER TABLE client
    ADD CONSTRAINT ck_client_type  CHECK (type_client IN ('particulier', 'entreprise', 'administration')),
    ADD CONSTRAINT ck_client_email CHECK (email IS NULL OR email LIKE '%@%'),
    ADD CONSTRAINT uq_client_niu   UNIQUE (niu_client);

ALTER TABLE journal
    ADD CONSTRAINT ck_journal_action CHECK (action IN ('creation', 'modification', 'suppression', 'emission', 'paiement', 'connexion'));

ALTER TABLE adresse
    ADD CONSTRAINT ck_adresse_nature CHECK (nature_adresse IN ('facturation', 'livraison', 'siege')),
    ADD CONSTRAINT uq_adresse_id_client UNIQUE (id_adresse, code_client);

ALTER TABLE article
    ADD CONSTRAINT ck_article_nature CHECK (nature_article IN ('produit', 'service')),
    ADD CONSTRAINT ck_article_prix   CHECK (prix_catalogue_ht >= 0);

ALTER TABLE document
    ADD CONSTRAINT ck_document_type   CHECK (type_document IN ('DEVIS', 'FACTURE', 'AVOIR')),
    ADD CONSTRAINT ck_document_statut CHECK (statut IN ('brouillon', 'emis', 'accepte', 'refuse', 'paye', 'annule')),
    ADD CONSTRAINT ck_document_remise CHECK (taux_remise IS NULL OR (taux_remise >= 0 AND taux_remise <= 100)),
    ADD CONSTRAINT ck_document_montant_remise CHECK (montant_remise IS NULL OR montant_remise >= 0),
    ADD CONSTRAINT ck_document_exoneration CHECK (NOT exonere OR motif_exoneration IS NOT NULL),
    ADD CONSTRAINT ck_document_dates CHECK (date_emission IS NULL OR date_emission >= date_creation),
    ADD CONSTRAINT ck_document_emission_statut CHECK (
        (statut <> 'brouillon' OR date_emission IS NULL)
        AND (statut NOT IN ('emis', 'accepte', 'refuse', 'paye') OR date_emission IS NOT NULL));

ALTER TABLE devis
    ADD CONSTRAINT ck_devis_validite CHECK (duree_validite_jours > 0);

ALTER TABLE section
    ADD CONSTRAINT ck_section_num CHECK (num_section > 0);

ALTER TABLE ligne
    ADD CONSTRAINT ck_ligne_num          CHECK (num_ligne > 0),
    ADD CONSTRAINT ck_ligne_quantite     CHECK (quantite > 0),
    ADD CONSTRAINT ck_ligne_nb_jours     CHECK (nb_jours IS NULL OR nb_jours > 0),
    ADD CONSTRAINT ck_ligne_nb_personnes CHECK (nb_personnes IS NULL OR nb_personnes > 0),
    ADD CONSTRAINT ck_ligne_pu           CHECK (pu_applique_ht >= 0);

ALTER TABLE reglement
    ADD CONSTRAINT ck_reglement_montant CHECK (montant > 0),
    ADD CONSTRAINT ck_reglement_mode    CHECK (mode_paiement IN ('especes', 'virement', 'cheque', 'mobile_money', 'carte'));

ALTER TABLE compteur_numero
    ADD CONSTRAINT ck_compteur_dernier CHECK (dernier_numero >= 0);


ALTER TABLE journal
    ADD CONSTRAINT fk_journal_utilisateur FOREIGN KEY (id_utilisateur)
        REFERENCES utilisateur (id_utilisateur) ON DELETE RESTRICT;     -- la trace d'audit doit garder son auteur

ALTER TABLE adresse
    ADD CONSTRAINT fk_adresse_client FOREIGN KEY (code_client)
        REFERENCES client (code_client) ON DELETE RESTRICT;              -- client archive, jamais supprime

ALTER TABLE article
    ADD CONSTRAINT fk_article_unite   FOREIGN KEY (code_unite)
        REFERENCES unite (code_unite) ON DELETE RESTRICT,
    ADD CONSTRAINT fk_article_famille FOREIGN KEY (code_famille)
        REFERENCES famille (code_famille) ON DELETE RESTRICT;

ALTER TABLE document
    ADD CONSTRAINT fk_document_entreprise FOREIGN KEY (id_entreprise)
        REFERENCES entreprise (id_entreprise) ON DELETE RESTRICT,
    ADD CONSTRAINT fk_document_taux_tva   FOREIGN KEY (code_taux)
        REFERENCES taux_tva (code_taux) ON DELETE RESTRICT,
    ADD CONSTRAINT fk_document_client     FOREIGN KEY (code_client)
        REFERENCES client (code_client) ON DELETE RESTRICT,
    -- cles composites : l'adresse doit appartenir au client du document
    ADD CONSTRAINT fk_document_adresse_facturation FOREIGN KEY (id_adresse_facturation, code_client)
        REFERENCES adresse (id_adresse, code_client) ON DELETE RESTRICT,
    ADD CONSTRAINT fk_document_adresse_execution FOREIGN KEY (id_adresse_execution, code_client)
        REFERENCES adresse (id_adresse, code_client) ON DELETE RESTRICT;

ALTER TABLE devis
    ADD CONSTRAINT fk_devis_document FOREIGN KEY (id_document)
        REFERENCES document (id_document) ON DELETE CASCADE;

ALTER TABLE facture
    ADD CONSTRAINT fk_facture_document FOREIGN KEY (id_document)
        REFERENCES document (id_document) ON DELETE CASCADE,
    ADD CONSTRAINT fk_facture_devis FOREIGN KEY (id_devis)
        REFERENCES devis (id_document) ON DELETE RESTRICT;               -- un devis converti ne disparait pas

ALTER TABLE avoir
    ADD CONSTRAINT fk_avoir_document FOREIGN KEY (id_document)
        REFERENCES document (id_document) ON DELETE CASCADE,
    ADD CONSTRAINT fk_avoir_facture FOREIGN KEY (id_facture)
        REFERENCES facture (id_document) ON DELETE RESTRICT;             -- une facture avoiree est conservee

ALTER TABLE section
    ADD CONSTRAINT fk_section_document FOREIGN KEY (id_document)
        REFERENCES document (id_document) ON DELETE CASCADE;

ALTER TABLE ligne
    ADD CONSTRAINT fk_ligne_section FOREIGN KEY (id_document, num_section)
        REFERENCES section (id_document, num_section) ON DELETE CASCADE,
    ADD CONSTRAINT fk_ligne_article FOREIGN KEY (ref_article)
        REFERENCES article (ref_article) ON DELETE RESTRICT;

ALTER TABLE reglement
    ADD CONSTRAINT fk_reglement_facture FOREIGN KEY (id_document)
        REFERENCES facture (id_document) ON DELETE RESTRICT;             -- un paiement est une piece comptable

-- ---------- Index (EBD-09) ----------
CREATE INDEX idx_document_client_emission ON document (code_client, date_emission);

-- Articles les plus vendus (regroupement et jointure sur la reference) :
--   SELECT ref_article, SUM(quantite) FROM ligne GROUP BY ref_article ORDER BY 2 DESC;
CREATE INDEX idx_ligne_article ON ligne (ref_article);

-- Encaissements d'une periode :
--   SELECT SUM(montant) FROM reglement WHERE date_reglement BETWEEN '2026-03-01' AND '2026-03-31';
CREATE INDEX idx_reglement_date ON reglement (date_reglement);

-- Factures impayees echues :
--   SELECT * FROM facture WHERE date_echeance < CURRENT_DATE;
CREATE INDEX idx_facture_echeance ON facture (date_echeance);

-- Devis a relancer (devis emis non repondus) :
--   SELECT * FROM document WHERE type_document = 'DEVIS' AND statut = 'emis';
CREATE INDEX idx_document_type_statut ON document (type_document, statut);

-- Index sur cle etrangere (adresses d'un client)
CREATE INDEX idx_adresse_client ON adresse (code_client);

-- ---------- Declencheurs (EBD-06) ----------

-- Un brouillon recoit un numero provisoire BRO-<id> ; le numero officiel sans trou
-- est attribue a l'emission par la fonction emettre_document (EBD-05).
CREATE OR REPLACE FUNCTION fn_numero_brouillon() RETURNS trigger AS $$
BEGIN
    IF NEW.numero IS NULL THEN
        NEW.numero := 'BRO-' || NEW.id_document;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_document_numero BEFORE INSERT ON document
    FOR EACH ROW EXECUTE FUNCTION fn_numero_brouillon();

-- La ligne de sous-type doit correspondre au type_document du document (exclusivite XT).
CREATE OR REPLACE FUNCTION fn_verifie_sous_type() RETURNS trigger AS $$
DECLARE
    v_type VARCHAR(20);
BEGIN
    SELECT type_document INTO v_type FROM document WHERE id_document = NEW.id_document;
    IF v_type IS DISTINCT FROM TG_ARGV[0] THEN
        RAISE EXCEPTION 'Le document % est de type %, pas %', NEW.id_document, v_type, TG_ARGV[0];
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_devis_type   BEFORE INSERT OR UPDATE ON devis
    FOR EACH ROW EXECUTE FUNCTION fn_verifie_sous_type('DEVIS');
CREATE TRIGGER trg_facture_type BEFORE INSERT OR UPDATE ON facture
    FOR EACH ROW EXECUTE FUNCTION fn_verifie_sous_type('FACTURE');
CREATE TRIGGER trg_avoir_type   BEFORE INSERT OR UPDATE ON avoir
    FOR EACH ROW EXECUTE FUNCTION fn_verifie_sous_type('AVOIR');

-- RG-15 : une facture emise ne peut ni etre modifiee ni supprimee.
-- Seule exception : le statut peut passer a 'paye' ou 'annule'.
CREATE OR REPLACE FUNCTION fn_interdit_modif_facture_emise() RETURNS trigger AS $$
BEGIN
    IF OLD.type_document = 'FACTURE' AND OLD.statut <> 'brouillon' THEN
        IF TG_OP = 'DELETE' THEN
            RAISE EXCEPTION 'RG-15 : la facture % est emise, suppression interdite', OLD.numero;
        END IF;
        IF (to_jsonb(NEW) - 'statut') IS DISTINCT FROM (to_jsonb(OLD) - 'statut')
           OR NOT (NEW.statut = OLD.statut OR NEW.statut IN ('paye', 'annule')) THEN
            RAISE EXCEPTION 'RG-15 : la facture % est emise, modification interdite', OLD.numero;
        END IF;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_document_facture_emise BEFORE UPDATE OR DELETE ON document
    FOR EACH ROW EXECUTE FUNCTION fn_interdit_modif_facture_emise();

-- RG-15 (suite) : sections, lignes et ligne facture d'une facture emise sont verrouillees.
CREATE OR REPLACE FUNCTION fn_interdit_modif_lignes_facture_emise() RETURNS trigger AS $$
DECLARE
    v_id     INT;
    v_type   VARCHAR(20);
    v_statut VARCHAR(20);
    v_numero VARCHAR(30);
BEGIN
    IF TG_OP = 'INSERT' THEN
        v_id := NEW.id_document;
    ELSE
        v_id := OLD.id_document;
    END IF;
    SELECT type_document, statut, numero INTO v_type, v_statut, v_numero
      FROM document WHERE id_document = v_id;
    IF v_type = 'FACTURE' AND v_statut <> 'brouillon' THEN
        RAISE EXCEPTION 'RG-15 : la facture % est emise, ses lignes ne peuvent plus etre modifiees', v_numero;
    END IF;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_section_facture_emise BEFORE INSERT OR UPDATE OR DELETE ON section
    FOR EACH ROW EXECUTE FUNCTION fn_interdit_modif_lignes_facture_emise();
CREATE TRIGGER trg_ligne_facture_emise   BEFORE INSERT OR UPDATE OR DELETE ON ligne
    FOR EACH ROW EXECUTE FUNCTION fn_interdit_modif_lignes_facture_emise();
CREATE TRIGGER trg_facture_facture_emise BEFORE UPDATE OR DELETE ON facture
    FOR EACH ROW EXECUTE FUNCTION fn_interdit_modif_lignes_facture_emise();

-- Un reglement ne peut concerner qu'une facture emise.
CREATE OR REPLACE FUNCTION fn_reglement_facture_emise() RETURNS trigger AS $$
DECLARE
    v_statut VARCHAR(20);
BEGIN
    SELECT statut INTO v_statut FROM document WHERE id_document = NEW.id_document;
    IF v_statut IN ('brouillon', 'annule') THEN
        RAISE EXCEPTION 'Reglement impossible : la facture % est au statut %', NEW.id_document, v_statut;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_reglement_facture BEFORE INSERT ON reglement
    FOR EACH ROW EXECUTE FUNCTION fn_reglement_facture_emise();

-- ---------- Roles SQL et droits (EBD-10) ----------
-- L'application ne se connecte jamais avec le super-utilisateur : elle utilise app_factures.

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_consultation') THEN
        CREATE ROLE role_consultation NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_commercial') THEN
        CREATE ROLE role_commercial NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_comptable') THEN
        CREATE ROLE role_comptable NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'role_admin_bd') THEN
        CREATE ROLE role_admin_bd NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_factures') THEN
        CREATE ROLE app_factures LOGIN PASSWORD 'ChangeMe_2026';   -- a changer !
    END IF;
END
$$;

GRANT role_commercial, role_comptable TO app_factures;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;

GRANT SELECT ON ALL TABLES IN SCHEMA public TO role_consultation, role_commercial, role_comptable;
REVOKE SELECT ON utilisateur, compteur_numero FROM role_consultation, role_commercial, role_comptable;

-- Commercial : clients, adresses, devis et contenu des documents (pas de reglements)
GRANT INSERT, UPDATE ON client, adresse, devis TO role_commercial;
GRANT INSERT, UPDATE, DELETE ON section, ligne TO role_commercial, role_comptable;
GRANT INSERT, UPDATE ON document TO role_commercial, role_comptable;

-- Comptable : factures, avoirs, reglements
GRANT INSERT, UPDATE ON facture, avoir, reglement TO role_comptable;

-- Journal : ajout seulement (trace d'audit non modifiable)
GRANT INSERT ON journal TO role_commercial, role_comptable;

GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO role_commercial, role_comptable, role_admin_bd;
GRANT ALL ON ALL TABLES IN SCHEMA public TO role_admin_bd;
