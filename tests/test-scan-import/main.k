import models.io.upbound.dev.meta.v1alpha1 as metav1alpha1

# Importing an existing IRSA role, policy and attachment with
# managementPolicies ["Observe"] must plan no change:
#   - the RolePolicyAttachment carries the external name the provider
#     identifies it by, <role name>/<policy ARN>;
#   - role.forProvider and policy.forProvider replace what the composition
#     writes, key by key (tags: the whole tag map).
#
# assertResources compares maps as subsets, so every exact tag map is
# asserted together with its size: "(length(tags))".

_policy_document = """{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"s3:GetObject","Resource":"*"}]}"""

_role = "iam.aws.m.upbound.io/v1beta1"

# Tag keys and values YAML would read as something else if written unquoted.
_odd_tags = {
    "aws:cloudformation:stack-name" = "eksctl-prod/cluster: 1"
    "team/owner" = "platform team"
    "cost center" = "123"
    "enabled" = "true"
    "empty" = ""
    "null" = "null"
    "version" = "1.30"
    "note" = "a: b #c, {d} [e] 'f' \"g\""
    "yes" = "no"
}

_spec = lambda overrides: {str:} -> {str:} {
    {
        clusterName = "prod"
        accountId = "123456789012"
        oidc = "oidc.eks.us-east-1.amazonaws.com/id/ABC123"
        policy.document = _policy_document
        serviceAccount = {name = "loki", namespace = "observability"}
    } | overrides
}

_test = lambda name: str, spec: {str:}, assertions: [any] -> any {
    metav1alpha1.CompositionTest {
        metadata.name = name
        spec = {
            compositionPath = "apis/irsas/composition.yaml"
            xrdPath = "apis/irsas/definition.yaml"
            timeoutSeconds = 120
            validate = False
            xr = {
                apiVersion = "aws.hops.ops.com.ai/v1alpha1"
                kind = "IRSA"
                metadata = {name = "loki", namespace = "default"}
                spec = spec
            }
            assertResources = assertions
        }
    }
}

_attachment = lambda externalName: str -> any {
    {
        apiVersion = _role
        kind = "RolePolicyAttachment"
        metadata = {
            name = "prod-loki"
            annotations = {"crossplane.io/external-name" = externalName}
        }
        spec.managementPolicies = ["Observe"]
    }
}

_items = [
    # The role and policy keep the names they have in AWS; the attachment is
    # found by them.
    _test("import-attachment-external-name", _spec({
        managementPolicies = ["Observe"]
        role.externalName = "eksctl-prod-addon-loki-Role1-ABCDEF"
        policy = {document = _policy_document, externalName = "LokiStorage"}
    }), [
        _attachment("eksctl-prod-addon-loki-Role1-ABCDEF/arn:aws:iam::123456789012:policy/LokiStorage")
    ])

    # A customer managed policy with a path: the path is part of its ARN.
    _test("import-attachment-external-name-policy-path", _spec({
        managementPolicies = ["Observe"]
        role.externalName = "loki"
        policy = {
            document = _policy_document
            externalName = "LokiStorage"
            forProvider.path = "/teams/platform/"
        }
    }), [
        _attachment("loki/arn:aws:iam::123456789012:policy/teams/platform/LokiStorage")
        {
            apiVersion = _role
            kind = "Policy"
            metadata = {
                name = "prod-loki"
                annotations = {"crossplane.io/external-name" = "LokiStorage"}
            }
            spec.forProvider.path = "/teams/platform/"
        }
    ])

    # Without external names the role and policy are named after the managed
    # resources, and so is the attachment.
    _test("attachment-external-name-default-names", _spec({
        managementPolicies = ["Observe"]
        role.namePrefix = "irsa-"
    }), [
        _attachment("irsa-prod-loki/arn:aws:iam::123456789012:policy/prod-loki")
    ])

    # forProvider.tags is the whole tag map of that one resource: nothing the
    # composition stamps survives, and odd strings arrive intact.
    _test("import-tags-replace-stamped-tags", _spec({
        managementPolicies = ["Observe"]
        tags = {team = "platform"}
        role = {externalName = "loki", forProvider.tags = _odd_tags}
        policy = {document = _policy_document, forProvider.tags = {}}
    }), [
        {
            apiVersion = _role
            kind = "Role"
            metadata.name = "prod-loki"
            spec.forProvider = {
                tags = _odd_tags
                "(length(tags))" = len(_odd_tags)
            }
        }
        {
            apiVersion = _role
            kind = "Policy"
            metadata.name = "prod-loki"
            spec.forProvider = {
                "(length(tags))" = 0
            }
        }
    ])

    # Tags of one resource stated, the other left alone: the other keeps the
    # stamped tags.
    _test("import-tags-one-resource-only", _spec({
        tags = {team = "platform"}
        role.forProvider.tags = {Owner = "data"}
    }), [
        {
            apiVersion = _role
            kind = "Role"
            metadata.name = "prod-loki"
            spec.forProvider = {
                tags = {Owner = "data"}
                "(length(tags))" = 1
            }
        }
        {
            apiVersion = _role
            kind = "Policy"
            metadata.name = "prod-loki"
            spec.forProvider = {
                tags = {
                    Name = "prod-loki"
                    team = "platform"
                    "hops.ops.com.ai/managed" = "true"
                    "hops.ops.com.ai/irsa" = "loki"
                }
                "(length(tags))" = 4
            }
        }
    ])

    # No forProvider: exactly the tags the composition has always written.
    _test("tags-absent-unchanged", _spec({
        tags = {team = "platform"}
    }), [
        {
            apiVersion = _role
            kind = "Role"
            metadata.name = "prod-loki"
            spec.forProvider = {
                tags = {
                    Name = "prod-loki"
                    team = "platform"
                    "hops.ops.com.ai/managed" = "true"
                    "hops.ops.com.ai/irsa" = "loki"
                }
                "(length(tags))" = 4
            }
        }
    ])

    # Any other forProvider key replaces the composition's value too.
    _test("import-forprovider-replaces-fixed-values", _spec({
        managementPolicies = ["Observe"]
        role = {
            externalName = "loki"
            forProvider = {
                assumeRolePolicy = """{"Version":"2012-10-17","Statement":[]}"""
                path = "/service/"
                maxSessionDuration = 7200
            }
        }
        policy = {
            document = _policy_document
            forProvider = {
                policy = """{"Version":"2012-10-17","Statement":[{"Effect":"Deny","Action":"*","Resource":"*"}]}"""
                description = "Loki: chunks & ruler <storage>"
            }
        }
    }), [
        {
            apiVersion = _role
            kind = "Role"
            metadata.name = "prod-loki"
            spec.forProvider = {
                assumeRolePolicy = """{"Version":"2012-10-17","Statement":[]}"""
                path = "/service/"
                maxSessionDuration = 7200
            }
        }
        {
            apiVersion = _role
            kind = "Policy"
            metadata.name = "prod-loki"
            spec.forProvider = {
                policy = """{"Version":"2012-10-17","Statement":[{"Effect":"Deny","Action":"*","Resource":"*"}]}"""
                description = "Loki: chunks & ruler <storage>"
            }
        }
    ])
]

items = _items
