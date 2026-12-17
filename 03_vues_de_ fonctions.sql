-- ---------- Vue 1 : HT, remise, TVA, TTC par document ----------
CREATE OR REPLACE VIEW v_totaux_document AS
WITH lignes AS (
    SELECT id_document,
           SUM(ROUND(quantite * COALESCE(nb_jours, 1) * COALESCE(nb_personnes, 1) * pu_applique_ht, 0)) AS total_ht
      FROM ligne
     GROUP BY id_document
),
base AS (
    SELECT d.id_document, d.numero, d.type_document, d.statut, d.code_client,
           d.date_creation, d.date_emission, d.exonere,
           CASE WHEN d.exonere THEN 0 ELSE t.taux END AS taux_tva,
           COALESCE(l.total_ht, 0) AS total_ht,
           ROUND(COALESCE(l.total_ht, 0) * COALESCE(d.taux_remise, 0) / 100, 0) AS remise
      FROM document d
      JOIN taux_tva t ON t.code_taux = d.code_taux
      LEFT JOIN lignes l ON l.id_document = d.id_document
)
SELECT id_document, numero, type_document, statut, code_client, date_creation, date_emission,
       total_ht::NUMERIC(14,0)                                              AS total_ht,
       remise::NUMERIC(14,0)                                                AS remise,
       (total_ht - remise)::NUMERIC(14,0)                                   AS net_ht,
       taux_tva,
       ROUND((total_ht - remise) * taux_tva / 100, 0)::NUMERIC(14,0)        AS tva,
       ((total_ht - remise) + ROUND((total_ht - remise) * taux_tva / 100, 0))::NUMERIC(14,0) AS ttc
  FROM base;

-- ---------- Vue 2 : reste a payer par facture emise ----------
CREATE OR REPLACE VIEW v_reste_a_payer AS
SELECT f.id_document,
       t.numero,
       t.code_client,
       c.nom_client,
       t.date_emission,
       f.date_echeance,
       t.ttc,
       COALESCE(a.total_avoirs, 0)::NUMERIC(14,0) AS total_avoirs,
       COALESCE(r.total_regle, 0)::NUMERIC(14,0)  AS total_regle,
       (t.ttc - COALESCE(a.total_avoirs, 0) - COALESCE(r.total_regle, 0))::NUMERIC(14,0) AS reste_a_payer
  FROM facture f
  JOIN v_totaux_document t ON t.id_document = f.id_document
  JOIN client c ON c.code_client = t.code_client
  LEFT JOIN (SELECT id_document, SUM(montant) AS total_regle
               FROM reglement GROUP BY id_document) r ON r.id_document = f.id_document
  LEFT JOIN (SELECT av.id_facture, SUM(ta.ttc) AS total_avoirs
               FROM avoir av
               JOIN v_totaux_document ta ON ta.id_document = av.id_document
              WHERE ta.statut NOT IN ('brouillon', 'annule')
              GROUP BY av.id_facture) a ON a.id_facture = f.id_document
 WHERE t.statut NOT IN ('brouillon', 'annule');

-- ---------- Fonction : emission d'un document (EBD-05 et EBD-08) ----------
-- Le compteur (type, annee) est verrouille par SELECT ... FOR UPDATE et mis a jour
-- dans la meme transaction que l'emission : pas de numero perdu.
CREATE OR REPLACE FUNCTION emettre_document(p_id_document INT, p_date_emission DATE DEFAULT CURRENT_DATE)
RETURNS VARCHAR AS $$
DECLARE
    v_doc     document%ROWTYPE;
    v_annee   INT;
    v_dernier INT;
    v_prefixe VARCHAR(3);
    v_numero  VARCHAR(30);
    v_remise  NUMERIC(14,0);
BEGIN
    SELECT * INTO v_doc FROM document WHERE id_document = p_id_document FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Document % introuvable', p_id_document;
    END IF;
    IF v_doc.statut <> 'brouillon' THEN
        RAISE EXCEPTION 'Le document % n''est pas un brouillon (statut : %)', p_id_document, v_doc.statut;
    END IF;
    IF p_date_emission < v_doc.date_creation THEN
        RAISE EXCEPTION 'La date d''emission ne peut pas preceder la date de creation';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ligne WHERE id_document = p_id_document) THEN
        RAISE EXCEPTION 'Le document % ne contient aucune ligne', p_id_document;
    END IF;

    v_annee := EXTRACT(YEAR FROM p_date_emission)::INT;

    INSERT INTO compteur_numero (type_document, annee, dernier_numero)
    VALUES (v_doc.type_document, v_annee, 0)
    ON CONFLICT (type_document, annee) DO NOTHING;

    SELECT dernier_numero INTO v_dernier
      FROM compteur_numero
     WHERE type_document = v_doc.type_document AND annee = v_annee
       FOR UPDATE;

    v_dernier := v_dernier + 1;

    UPDATE compteur_numero
       SET dernier_numero = v_dernier
     WHERE type_document = v_doc.type_document AND annee = v_annee;

    IF v_doc.type_document = 'DEVIS' THEN
        v_prefixe := 'DEV';
    ELSIF v_doc.type_document = 'FACTURE' THEN
        v_prefixe := 'FAC';
    ELSE
        v_prefixe := 'AVO';
    END IF;
    v_numero := v_prefixe || '-' || v_annee || '-' || LPAD(v_dernier::TEXT, 4, '0');

    SELECT remise INTO v_remise FROM v_totaux_document WHERE id_document = p_id_document;

    UPDATE document
       SET numero         = v_numero,
           date_emission  = p_date_emission,
           statut         = 'emis',
           montant_remise = v_remise
     WHERE id_document = p_id_document;

    RETURN v_numero;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ---------- Droits sur les vues et la fonction ----------
GRANT SELECT ON v_totaux_document, v_reste_a_payer
    TO role_consultation, role_commercial, role_comptable, role_admin_bd;

REVOKE EXECUTE ON FUNCTION emettre_document(INT, DATE) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION emettre_document(INT, DATE) TO role_comptable, role_admin_bd;
