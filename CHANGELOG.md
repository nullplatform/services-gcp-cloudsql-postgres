# Changelog

## [1.3.0](https://github.com/nullplatform/services-gcp-cloudsql-postgres/compare/v1.2.0...v1.3.0) (2026-12-16)


### Features

* export a postgresql:// URL for drivers that do not take JDBC ([4717693](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/471769321878c11d7ad924aabdb12b70fd4b7c67))
* keep deletion protection on until the delete action ([5e04940](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/5e04940227fc101bc4f9d8b1f0432ab66f0dfe25))

## [1.2.0](https://github.com/nullplatform/services-gcp-cloudsql-postgres/compare/v1.1.1...v1.2.0) (2026-12-16)


### Features

* in-place PostgreSQL major upgrade on update ([4844433](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/48444334231c85b4bb2a6196e89334c69c61b35d))
* run-ddl-query and run-dml-query actions on Cloud SQL ([c713d1f](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/c713d1fae6231569d9cd752a83a0ddc9deea764a))

## [1.1.1](https://github.com/nullplatform/services-gcp-cloudsql-postgres/compare/v1.1.0...v1.1.1) (2026-12-16)


### Bug Fixes

* **deps:** bump nullplatform/scopes/worker-bridge from 2.0.7 to 2.0.9 ([#10](https://github.com/nullplatform/services-gcp-cloudsql-postgres/issues/10)) ([442c5e4](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/442c5e4efd8c4ccbcd83a12453173f92381ab270))
* **deps:** update dependency opentofu/opentofu to v1.13.11 ([#9](https://github.com/nullplatform/services-gcp-cloudsql-postgres/issues/9)) ([efecd59](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/efecd59e6f331040a7578a9a8ec49f8f43914ba4))

## [1.1.0](https://github.com/nullplatform/services-gcp-cloudsql-postgres/compare/v1.0.1...v1.1.0) (2026-11-19)


### Features

* **package:** publish the service as a global package ([7b557d7](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/7b557d78c9bcdc15a3feb2ac4db2a22234d4b7b2))
* **package:** publish the service as a global package ([ce9daac](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/ce9daac3c71b18e1f74e0841a16bff7a72a4e88d))

## [1.0.1](https://github.com/nullplatform/services-gcp-cloudsql-postgres/compare/v1.0.0...v1.0.1) (2026-11-16)


### Bug Fixes

* **deps:** update dependency opentofu/opentofu to v1.13.9 ([#5](https://github.com/nullplatform/services-gcp-cloudsql-postgres/issues/5)) ([632de39](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/632de394ffd24f9f871c4041cacdc52765086803))

## 1.0.0 (2026-11-05)


### Features

* add the GCP Cloud SQL for PostgreSQL service ([d892287](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/d892287b9582017123fd5d1758ec2a0953d23c3e))
* add the GCP Cloud SQL for PostgreSQL service ([9f4e604](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/9f4e604e8f7b81e215ca94cb63a1bc46fd37df03))
* **deployment:** turn on the PostgreSQL audit logging flags ([a24fc4e](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/a24fc4ea656364abb089766212eafbd76fbf5af0))


### Bug Fixes

* **build_context:** stop caller input from retargeting the instance or a role ([976ad44](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/976ad44f78d927e5af7cf65996f9f9d5a8f32f83))
* **delete:** pass valid placeholders when the create never stored its attributes ([a6a5a2f](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/a6a5a2f7404413353534258d3ea53a3adc699df5))
* **deps:** bump nullplatform/scopes/worker-bridge from 2.0.1 to 2.0.7 ([427df74](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/427df744ae4af6ada0374d176b00c004576bb1ee))
* **deps:** bump nullplatform/scopes/worker-bridge from 2.0.1 to 2.0.7 ([1afdba2](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/1afdba2dad1e8089dbe1f9513d5dfb06b5cb9634))
* **deps:** bump OpenTofu from 1.13.1 to 1.13.2 ([0c57ab2](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/0c57ab27495d96bba5fea2a5d10732c5d685d0be))
* **requirements:** accept google provider 5.x for stacks pinned to 5 ([d3ca56f](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/d3ca56f80efe83a17d4463f9d972d5fdd580164d))
* **requirements:** output the plain tfstate bucket name ([1636789](https://github.com/nullplatform/services-gcp-cloudsql-postgres/commit/16367898ab4f81bcbd4239896a528564a6d490a4))

## Changelog
