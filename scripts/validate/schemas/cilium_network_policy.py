from . import ValidatorBase
from schema import Schema, And, Optional


class Validator(ValidatorBase):
    def __init__(self, *args, **kwargs):
        super(Validator, self).__init__(*args, **kwargs)
        self.name = "cilium_network_policy"
        self.validators = [
            {
                "name": "generic",
                "filter": Schema(
                    {
                        "apiVersion": And(str, lambda x: x == "cilium.io/v2"),
                        "kind": And(str, lambda x: x == "CiliumNetworkPolicy"),
                    },
                    ignore_extra_keys=True,
                ),
                "check": [
                    {
                        "name": "generic",
                        "schema": Schema(
                            {
                                "metadata": {
                                    "name": str,
                                    "namespace": str,
                                },
                            },
                            ignore_extra_keys=True,
                        ),
                    },
                    {
                        "name": "ingress_not_empty",
                        "schema": Schema(
                            {
                                "spec": {
                                    Optional("ingress"): And(
                                        list, lambda x: len(x) > 0
                                    ),
                                },
                            },
                            ignore_extra_keys=True,
                        ),
                    },
                    {
                        "name": "egress_not_empty",
                        "schema": Schema(
                            {
                                "spec": {
                                    Optional("egress"): And(
                                        list, lambda x: len(x) > 0
                                    ),
                                },
                            },
                            ignore_extra_keys=True,
                        ),
                    },
                ],
            },
        ]
